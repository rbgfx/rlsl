# frozen_string_literal: true

require "prism"
require "set"

require_relative "ir/nodes"
require_relative "compilation_unit"
require_relative "source_unit"
require_relative "source_extractor"
require_relative "builtins"
require_relative "ast_visitor"
require_relative "type_inference"
require_relative "target_capability_validator"
require_relative "definition_sorter"
require_relative "helper_uniforms"
require_relative "hidden_textures"
require_relative "mutation_analyzer"
require_relative "return_flow_validator"
require_relative "emitters/base_emitter"
require_relative "emitters/target_emitter"
require_relative "emitters/c_emitter"
require_relative "emitters/msl_emitter"
require_relative "emitters/wgsl_emitter"
require_relative "emitters/glsl_emitter"

module RLSL
  module Prism
    class Transpiler
      TARGETS = {
        c: Emitters::CEmitter,
        msl: Emitters::MSLEmitter,
        wgsl: Emitters::WGSLEmitter,
        glsl: Emitters::GLSLEmitter
      }.freeze

      attr_reader :uniforms, :custom_functions

      def self.helpers_in(ir)
        IR::Traversal.each(ir).grep(IR::FunctionDefinition).to_h { |function| [function.name, :ruby] }
      end

      def self.helper_uniforms_in(ir)
        IR::Traversal.each(ir).grep(IR::FunctionDefinition).to_h { |function| [function.name, function.uniforms] }
      end

      def initialize(uniforms = {}, custom_functions = {}, globals: {}, helpers: {}, helper_uniforms: {}, fragment_type: nil)
        @uniforms = uniforms
        @custom_functions = custom_functions
        @globals = globals
        @helpers = helpers
        @helper_uniforms = helper_uniforms
        @fragment_type = fragment_type
        @source_extractor = SourceExtractor.new
      end

      def compile_block(block)
        compile_unit(@source_extractor.extract_unit(block))
      end

      def compile_source(source)
        compile_unit(source_unit(source))
      end

      def compile_helpers(block, function_signatures = {})
        compile_unit(
          @source_extractor.extract_unit(block).without_params,
          function_signatures: function_signatures
        )
      end

      def compile_helpers_source(source, function_signatures = {})
        compile_unit(
          source_unit(source).without_params,
          function_signatures: function_signatures
        )
      end

      def emit(target, compilation:, needs_return: true)
        emitter = resolve_emitter(target, compilation.ir)
        validate_target_capabilities!(compilation.ir, target)
        validate_helper_constants!(compilation.ir, target) unless needs_return
        ReturnFlowValidator.new.validate!(compilation.ir, needs_return: needs_return)
        emitter.emit(compilation.ir, needs_return: needs_return)
      end

      def transpile(block, target)
        emit(target, compilation: compile_block(block))
      end

      def transpile_source(source, target)
        emit(target, compilation: compile_source(source))
      end

      def transpile_helpers(block, target, function_signatures = {})
        emit(
          target,
          needs_return: false,
          compilation: compile_helpers(block, function_signatures)
        )
      end

      def transpile_helpers_source(source, target, function_signatures = {})
        emit(
          target,
          needs_return: false,
          compilation: compile_helpers_source(source, function_signatures)
        )
      end

      private

      def source_unit(source)
        return source if source.is_a?(SourceUnit)

        SourceUnit.from_source(source)
      end

      def build_ir(unit)
        visitor = ASTVisitor.new(
          uniforms: @uniforms,
          params: unit.params,
          source_name: unit.source_name,
          line_offset: unit.line_offset,
          column_offset: unit.column_offset
        )
        visitor.parse(unit.body)
      end

      def compile_unit(unit, function_signatures: nil)
        ir = build_ir(unit)
        ir = DefinitionSorter.new.sort(ir) if function_signatures
        apply_function_signatures(ir, function_signatures || {})
        MutationAnalyzer.new.analyze(ir)
        infer_ir(ir)
        HelperUniforms.annotate(ir, @helper_uniforms)
        CompilationUnit.new(source_unit: unit, ir: ir)
      end

      def infer_ir(ir)
        inference = TypeInference.new(
          @uniforms,
          @custom_functions,
          globals: @globals,
          helpers: @helpers.merge(self.class.helpers_in(ir))
        )
        register_pipeline_symbols(inference)
        inference.infer(ir)
        inference.validate_return_types!(ir, @fragment_type, "Shader fragment") if @fragment_type
      end

      def register_pipeline_symbols(inference)
        inference.register(:frag_coord, :vec2)
        inference.register(:resolution, :vec2)
      end

      def resolve_emitter(target, ir)
        emitter_class = TARGETS[target.to_sym]
        raise RLSL::Error, "Unknown target: #{target}" unless emitter_class

        emitter_class.new(hidden_textures: HiddenTextures.find(ir, @uniforms, target.to_sym))
      end

      def validate_target_capabilities!(ir, target)
        TargetCapabilityValidator.new.validate!(ir, target)
      end

      # The compilers of the targets see these values before a shader runs.
      def validate_helper_constants!(ir, target)
        return unless ir.is_a?(IR::Block)

        methods = ir.statements.grep(IR::FunctionDefinition).map(&:name)
        ir.statements.grep(IR::GlobalDecl).each do |constant|
          IR::Traversal.each(constant.initializer) do |node|
            source = case node
                     when IR::VarRef
                       node.type == :uniforms ? "a uniform" : (node.name if %i[frag_coord resolution].include?(node.name))
                     when IR::FuncCall
                       "a helper on #{target.to_s.upcase}" if %i[glsl wgsl].include?(target.to_sym) && methods.include?(node.name)
                     end
            next unless source

            name = "#{'$' unless constant.is_const}#{constant.name}"
            raise SignatureError.new("#{name} of the helpers cannot come from #{source}; calculate it in the shader or in a method")
                                .with_source_location(constant.location)
          end
        end
      end

      def apply_function_signatures(ir, signatures)
        return unless ir.is_a?(IR::Block)

        defined = Set.new
        ir.statements.each do |stmt|
          next unless stmt.is_a?(IR::FunctionDefinition)

          unless defined.add?(stmt.name)
            raise SignatureError.new("Function #{stmt.name} is defined twice").with_source_location(stmt.location)
          end

          sig = signatures[stmt.name]
          unless sig
            params = ", params: { #{stmt.params.map { |name| "#{name}: :float" }.join(", ")} }" if stmt.params.any?
            raise SignatureError.new(
              "Function #{stmt.name} requires an explicit signature in functions, with the types that it uses; " \
              "write functions { define :#{stmt.name}, returns: :float#{params} }"
            ).with_source_location(stmt.location)
          end

          stmt.return_type = sig[:returns]
          stmt.param_types = sig[:params] || {}
          unless stmt.params == stmt.param_types.keys
            error = SignatureError.new(
              "Function #{stmt.name} parameters #{stmt.params.inspect} " \
              "do not match signature #{stmt.param_types.keys.inspect}"
            )
            raise error.with_source_location(stmt.location)
          end
        end
      end
    end
  end
end
