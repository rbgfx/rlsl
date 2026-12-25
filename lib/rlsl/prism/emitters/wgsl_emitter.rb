# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class WGSLEmitter < TargetEmitter
        PROFILE = TargetProfile.new(
          type_map: {
            float: "f32",
            int: "i32",
            bool: "bool",
            vec2: "vec2<f32>",
            vec3: "vec3<f32>",
            vec4: "vec4<f32>",
            mat2: "mat2x2<f32>",
            mat3: "mat3x3<f32>",
            mat4: "mat4x4<f32>",
            sampler2D: "texture_2d<f32>"
          },
          vector_constructors: {
            vec2: "vec2<f32>",
            vec3: "vec3<f32>",
            vec4: "vec4<f32>"
          },
          matrix_constructors: {
            mat2: "mat2x2<f32>",
            mat3: "mat3x3<f32>",
            mat4: "mat4x4<f32>"
          },
          texture_functions: {
            texture2D: "textureSample",
            texture: "textureSample",
            textureLod: "textureSampleLevel"
          },
          math_functions: {
            int: "i32",
            float: "f32",
            inversesqrt: "inverseSqrt"
          },
          default_type_name: "f32"
        ).freeze

        protected

        def target
          :wgsl
        end

        # WGSL has no precedence between && and ||, nor between comparisons.
        def emit_with_precedence(node, parent_op, side: :left)
          return super unless node.is_a?(IR::BinaryOp) && ambiguous?(node.operator, parent_op)

          "(#{emit(node)})"
        end

        def ambiguous?(operator, parent)
          return operator != parent if [operator, parent].all? { |name| %w[&& ||].include?(name) }

          [operator, parent].all? { |name| %w[== != < > <= >=].include?(name) }
        end

        def emit_var_decl(node)
          type = type_name(node.type || :float)
          name = variable_name(node.name)
          return "var #{name}: #{type}" unless node.initializer

          if node.initializer.is_a?(IR::ArrayLiteral)
            element_type_symbol = TypeShapes.element_type(node.type) || :float
            element_type = type_name(element_type_symbol)
            size = node.initializer.elements.length
            values = node.initializer.elements.map do |element|
              emit_typed_argument(element, element_type_symbol)
            end.join(", ")
            return "var #{name}: array<#{element_type}, #{size}> = array<#{element_type}, #{size}>(#{values})"
          end

          value = emit(node.initializer)
          binding = node.mutable ? "var" : "let"
          "#{binding} #{name}: #{type} = #{value}"
        end

        def emit_for_loop(node)
          variable = variable_name(node.variable)
          counter = loop_variable_mutated?(node) ? next_temporary_name("i") : variable
          start_val = emit(node.range_start)
          end_val = emit(node.range_end)
          body = emit_indented_block(node.body)
          body = "#{indent}  var #{variable}: i32 = #{counter};\n#{body}" if counter != variable

          comparison = node.exclude_end ? "<" : "<="
          return "for (var #{counter}: i32 = #{start_val}; #{counter} #{comparison} #{end_val}; #{counter}++) {\n#{body}#{indent}}" if node.range_end.is_a?(IR::Literal)

          bound = next_temporary_name("end")
          "let #{bound}: i32 = #{end_val};\n#{indent}for (var #{counter}: i32 = #{start_val}; #{counter} #{comparison} #{bound}; #{counter}++) {\n#{body}#{indent}}"
        end

        def emit_assignment(node)
          swizzle_assignment?(node) ? emit_swizzle_assignment(node) : super
        end

        def component_names(field)
          field.to_s.tr("stpq", "xyzw")
        end

        def emit_vector_equality(node)
          "#{node.operator == '==' ? 'all' : 'any'}(#{emit(node.left)} #{node.operator} #{emit(node.right)})"
        end

        def emit_statement(node, needs_return: false)
          lowered = conditional_statement(node)
          return super unless lowered

          declaration = super(IR::VarDecl.new(node.name, nil, node.type)) if node.is_a?(IR::VarDecl)
          "#{declaration}#{super(lowered)}"
        end

        def emit_terminal_statement(node)
          return super unless branching_ternary(node)

          emit_statement(IR::Return.new(node))
        end

        # WGSL has no conditional operator, and select evaluates both branches.
        def emit_ternary(node)
          if [node.then_expr, node.else_expr].any? { |branch| calls_helper?(branch) }
            raise TargetCapabilityError,
                  "WGSL conditional expressions inside a larger expression evaluate both branches, so they cannot " \
                  "call helper functions; assign the conditional to a variable first"
          end

          if Builtins.matrix_type?(node.type)
            raise TargetCapabilityError,
                  "WGSL conditional expressions inside a larger expression cannot choose between matrices; " \
                  "assign the conditional to a variable first"
          end

          then_expr = emit_typed_argument(node.then_expr, node.type)
          else_expr = emit_typed_argument(node.else_expr, node.type)
          "select(#{else_expr}, #{then_expr}, #{emit(node.condition)})"
        end

        def emit_shift(value, operator, count)
          "(#{value} #{operator} u32(#{count}))"
        end

        def modulo_function(type)
          Builtins.vector_type?(type) ? "rlsl_mod_#{type}" : super
        end

        def emit_func_call(node)
          return emit_diagonal_matrix(node) if Builtins.matrix_type?(node.name) && Builtins.scalar_type?(node.args.first.type) && node.args.one?
          return emit_named_call("rlsl_inverse_#{node.type}", node.args) if node.name.to_sym == :inverse
          if node.name.to_sym == :atan && node.args.length == 2
            return emit_named_call("atan2", node.args, expected_types: node.expected_arg_types)
          end

          super
        end

        def emit_diagonal_matrix(node)
          size = VECTOR_SIZES.fetch(Builtins.matrix_vector_result(node.name))
          identity = Array.new(size * size) { |index| (index % (size + 1)).zero? ? "1.0" : "0.0" }.join(", ")
          "(#{profile.matrix_constructors.fetch(node.name)}(#{identity}) * #{emit_promoted_operand(node.args.first, '*', :right)})"
        end

        def emit_function_definition(node)
          name = function_name(node.name)
          mutable_params = mutated_parameters(node)
          initializers = []
          sampler_params = {}
          params = node.params.flat_map do |param|
            type = node.param_types[param] || :float
            if type == :sampler2D
              if mutable_params.include?(param)
                raise TargetCapabilityError, "WGSL texture parameter #{param} cannot be reassigned"
              end

              sampler_params[param] = next_temporary_name("sampler")
              ["#{variable_name(param)}: #{type_name(type)}", "#{sampler_params[param]}: sampler"]
            elsif mutable_params.include?(param)
              argument = next_temporary_name("param")
              initializers << "#{indent}  var #{variable_name(param)}: #{type_name(type)} = #{argument};\n"
              ["#{argument}: #{type_name(type)}"]
            else
              ["#{variable_name(param)}: #{type_name(type)}"]
            end
          end.join(", ")

          if node.return_type.is_a?(Array)
            struct_def = emit_result_struct(name, node.return_type)
            body = with_return_struct_name("#{name}_result") do
              with_sampler_parameters(sampler_params) do
                with_return_type(node.return_type) { emit_indented_block(node.body, needs_return: true) }
              end
            end

            "#{struct_def}fn #{name}(#{params}) -> #{name}_result {\n#{initializers.join}#{body}#{indent}}\n"
          else
            return_type = type_name(node.return_type || :float)
            body = with_sampler_parameters(sampler_params) do
              with_return_type(node.return_type) { emit_indented_block(node.body, needs_return: true) }
            end

            "fn #{name}(#{params}) -> #{return_type} {\n#{initializers.join}#{body}#{indent}}\n"
          end
        end

        def emit_result_struct(func_name, types)
          fields = types.each_with_index.map do |type, index|
            "#{indent}v#{index}: #{type_name(type)},"
          end.join("\n")
          "struct #{func_name}_result {\n#{fields}\n}\n"
        end

        def emit_hoisted_declarations(node)
          node.hoisted_variables.map do |name, type|
            "#{indent}var #{variable_name(name)}: #{type_name(type || :float)};\n"
          end.join
        end

        def emit_global_decl(node)
          if node.initializer.is_a?(IR::ArrayLiteral)
            element_type_symbol = node.element_type || TypeShapes.element_type(node.initializer.type) || :float
            element_type = type_name(element_type_symbol)
            size = node.array_size || node.initializer.elements.length
            values = node.initializer.elements.map do |element|
              emit_typed_argument(element, element_type_symbol)
            end.join(", ")
            prefix = global_keyword(node)
            return "#{prefix} #{variable_name(node.name)}: array<#{element_type}, #{size}> = array<#{element_type}, #{size}>(#{values})"
          end

          prefix = global_keyword(node)
          "#{prefix} #{variable_name(node.name)}: #{type_name(node.type || :float)} = #{emit(node.initializer)}"
        end

        def emit_field_access(node)
          return ReservedNames.escape(node.field, target) if node.receiver.type == :uniforms && node.type == :sampler2D

          code = super
          return "(#{code} != 0)" if node.receiver.type == :uniforms && node.type == :bool

          code
        end

        def macro_node?(_node)
          false
        end

        def emit_texture_call(name, node)
          return "vec2<f32>(textureDimensions(#{emit(node.args[0])}))" if name == :textureSize
          return unless profile.texture_functions.key?(name) && node.args.length >= 2

          texture = emit(node.args[0])
          sampler = sampler_name(node.args[0], texture)
          uv = emit(node.args[1])
          lod = node.args[2] ? emit_typed_argument(node.args[2], :float) : "0.0"
          "textureSampleLevel(#{texture}, #{sampler}, #{uv}, #{lod})"
        end

        def emit_named_call(name, args, receiver: nil, expected_types: [])
          arguments = receiver ? [receiver, *args] : args
          rendered = arguments.each_with_index.flat_map do |argument, index|
            if expected_types[index] == :sampler2D
              texture = emit(argument)
              [texture, sampler_name(argument, texture)]
            else
              [emit_typed_argument(argument, expected_types[index])]
            end
          end
          "#{name}(#{rendered.join(', ')})"
        end

        def emit_multiple_assignment_target(target, declaration)
          declaration ? "var #{variable_name(target.name)}: #{type_name(target.type || :float)}" : variable_name(target.name)
        end

        def emit_temporary_declaration(type, name, value)
          "let #{name}: #{type} = #{value}"
        end

        def emit_tuple_value(node)
          expected_types = Array(current_return_type)
          elements = node.elements.each_with_index.map do |element, index|
            emit_typed_argument(element, expected_types[index])
          end.join(", ")
          "#{current_return_struct_name}(#{elements})"
        end

        private

        # Returns an if statement for a statement whose value select cannot choose.
        def conditional_statement(node)
          case node
          when IR::VarDecl
            choose(node.initializer) { |value| IR::Assignment.new(IR::VarRef.new(node.name, node.type), value) }
          when IR::Assignment
            choose(node.value) { |value| IR::Assignment.new(node.target, value) }
          when IR::Return
            choose(node.expression) { |value| IR::Return.new(value) }
          end
        end

        def choose(value)
          ternary = branching_ternary(value)
          return unless ternary

          IR::IfStatement.new(ternary.condition, yield(ternary.then_expr), yield(ternary.else_expr))
        end

        def branching_ternary(node)
          node = node.expression while node.is_a?(IR::Parenthesized)
          node if node.is_a?(IR::Ternary) && (Builtins.matrix_type?(node.type) || calls_helper?(node.then_expr) || calls_helper?(node.else_expr))
        end

        def calls_helper?(node)
          IR::Traversal.each(node).any? do |current|
            current.is_a?(IR::FuncCall) && current.helper?
          end
        end

        def global_keyword(node)
          return "var<private>" if !node.is_const && module_scope?
          return "var" unless node.is_const

          module_scope? || static_initializer?(node.initializer) ? "const" : "let"
        end

        def mutated_parameters(node)
          parameters = node.params.to_set
          IR::Traversal.each(node.body).each_with_object(Set.new) do |current, names|
            case current
            when IR::Assignment
              names.add(current.variable.name) if current.variable && parameters.include?(current.variable.name)
            when IR::MultipleAssignment
              current.targets.each { |target| names.add(target.name) if parameters.include?(target.name) }
            end
          end
        end

        def with_sampler_parameters(parameters)
          previous = @sampler_parameters
          @sampler_parameters = parameters
          yield
        ensure
          @sampler_parameters = previous
        end

        def sampler_name(argument, texture)
          return @sampler_parameters[argument.name] if argument.is_a?(IR::VarRef) && @sampler_parameters&.key?(argument.name)

          "#{texture}_sampler"
        end
      end
    end
  end
end
