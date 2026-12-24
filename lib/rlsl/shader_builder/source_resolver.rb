# frozen_string_literal: true

module RLSL
  class ShaderBuilder
    class SourceResolver
      def initialize(definition, transpiler_class: Prism::Transpiler)
        @definition = definition
        @transpiler_class = transpiler_class
      end

      def sources_for(target)
        [helpers_code(target), fragment_code(target)]
      end

      def translation_sources_for(target)
        [helpers_source(target), fragment_source(target)]
      end

      def helpers_code(target)
        helpers_source(target).code
      end

      def fragment_code(target)
        fragment_source(target).code
      end

      private

      def helpers_source(target)
        return source_snippet("") unless @definition.helpers_block
        return source_snippet(@definition.helpers_block.call) unless ruby_helpers?

        source_snippet(
          helpers_transpiler.emit(target, compilation: helpers_compilation, needs_return: false),
          format: :target
        )
      end

      def fragment_source(target)
        return source_snippet("") unless @definition.fragment_block
        if @definition.fragment_mode == :ruby_source
          source = @definition.fragment_block.call
          return source_snippet(fragment_transpiler.transpile_source(source, target), format: :target)
        end
        return source_snippet(@definition.fragment_block.call) unless ruby_fragment?

        source_snippet(fragment_transpiler.transpile(@definition.fragment_block, target), format: :target)
      end

      def source_snippet(code, format: :legacy)
        BaseTranslator::SourceSnippet.new(code: code.to_s, format: format)
      end

      def helpers_transpiler
        @helpers_transpiler ||= build_transpiler
      end

      def fragment_transpiler
        @fragment_transpiler ||= build_transpiler(
          globals: helper_globals,
          helpers: helper_origins,
          helper_uniforms: helper_uniforms,
          fragment_type: :vec3
        )
      end

      def build_transpiler(**context)
        @transpiler_class.new(@definition.uniforms, @definition.custom_functions, **context)
      end

      def helper_globals
        return {} unless @definition.helpers_block
        return extract_global_types(helpers_compilation.ir) if ruby_helpers?

        @definition.helpers_block.call.to_s.scan(/\b[A-Za-z_]\w*/).to_h { |name| [name.to_sym, nil] }
      end

      def helper_origins
        return {} unless @definition.helpers_block
        return Prism::Transpiler.helpers_in(helpers_compilation.ir) if ruby_helpers?

        called = @definition.helpers_block.call.to_s.scan(/\b([A-Za-z_]\w*)\s*\(/).flatten.map(&:to_sym)
        (@definition.custom_functions.keys & called).to_h { |name| [name, :c] }
      end

      def helper_uniforms
        ruby_helpers? && @definition.helpers_block ? Prism::Transpiler.helper_uniforms_in(helpers_compilation.ir) : {}
      end

      def helpers_compilation
        @helpers_compilation ||= if @definition.helpers_mode == :ruby_source
                                   helpers_transpiler.compile_helpers_source(
                                     @definition.helpers_block.call,
                                     @definition.custom_functions
                                   )
                                 else
                                   helpers_transpiler.compile_helpers(
                                     @definition.helpers_block,
                                     @definition.custom_functions
                                   )
                                 end
      end

      def extract_global_types(ir)
        return {} unless ir.is_a?(Prism::IR::Block)

        ir.statements.each_with_object({}) do |statement, globals|
          next unless statement.is_a?(Prism::IR::GlobalDecl)

          globals[statement.name] = statement.type
        end
      end

      def ruby_helpers?
        @definition.ruby_helpers?
      end

      def ruby_fragment?
        @definition.ruby_fragment?
      end
    end
  end
end
