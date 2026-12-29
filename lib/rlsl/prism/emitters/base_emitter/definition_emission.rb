# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class BaseEmitter
        module DefinitionEmission
          VECTOR_SIZES = { vec2: 2, vec3: 3, vec4: 4 }.freeze

          def emit_function_definition(node)
            name = function_name(node.name)
            params = node.params.map do |param|
              "#{type_name(node.param_types[param] || :float)} #{variable_name(param)}"
            end.concat(uniform_parameters(node.uniforms)).join(", ")

            if node.return_type.is_a?(Array)
              struct_def = emit_result_struct(name, node.return_type)
              body = with_return_struct_name("#{name}_result") do
                with_return_type(node.return_type) { emit_indented_block(node.body, needs_return: true) }
              end
              "#{function_alias(name)}#{struct_def}#{function_qualifier}#{name}_result #{name}(#{params}) {\n#{body}#{indent}}\n"
            else
              body = with_return_type(node.return_type) { emit_indented_block(node.body, needs_return: true) }
              "#{function_alias(name)}#{function_qualifier}#{type_name(node.return_type || :float)} #{name}(#{params}) {\n#{body}#{indent}}\n"
            end
          end

          def function_alias(_name)
            ""
          end

          def uniform_parameters(_uniforms)
            []
          end

          def emit_result_struct(func_name, types)
            fields = types.each_with_index.map { |type, index| "#{type_name(type)} v#{index};" }.join(" ")
            "typedef struct { #{fields} } #{func_name}_result;\n"
          end

          def current_return_struct_name
            @return_struct_name_stack.last || "result"
          end

          def emit_array_literal(node, for_static_init: false)
            element_type = TypeShapes.element_type(node.type)
            elements = node.write do |element|
              if for_static_init
                emit_for_static_init(element, true)
              else
                emit_typed_argument(element, element_type)
              end
            end
            "{#{elements}}"
          end

          def emit_for_static_init(node, for_static_init)
            return emit(node) unless for_static_init

            case node
            when IR::FuncCall
              if vector_literal?(node)
                size = VECTOR_SIZES.fetch(node.name)
                args = node.args.length == 1 ? node.args * size : node.args
                "{#{args.map { |arg| emit_for_static_init(arg, true) }.join(", ")}}"
              else
                emit(node)
              end
            when IR::ArrayLiteral
              emit_array_literal(node, for_static_init: true)
            else
              emit(node)
            end
          end

          # C and MSL only accept constant expressions here. Vector operations and
          # calls are not constant expressions, so they need another declaration.
          def static_initializer?(node)
            case node
            when IR::Literal, IR::BoolLiteral, IR::Constant
              true
            when IR::Parenthesized
              static_initializer?(node.expression)
            when IR::UnaryOp
              !Builtins.vector_type?(node.type) && static_initializer?(node.operand)
            when IR::BinaryOp
              !%w[% **].include?(node.operator) && [node.left, node.right].all? do |operand|
                !Builtins.vector_type?(operand.type) && static_initializer?(operand)
              end
            when IR::FuncCall
              vector_literal?(node) && node.args.all? { |arg| static_initializer?(arg) }
            when IR::ArrayLiteral
              node.elements.all? { |element| static_initializer?(element) }
            else
              false
            end
          end

          def global_qualifier(node)
            "#{'static ' if node.is_static}#{'const ' if node.is_const}"
          end

          def emit_computed_global(node)
            name = variable_name(node.name)
            value = emit(node.initializer)
            if node.initializer.is_a?(IR::ArrayLiteral)
              type = type_name(node.element_type || :float)
              size = "[#{node.array_size || node.initializer.length}]"
              return "#define #{name} ((const #{type}#{size})#{value})" if module_scope?
            else
              return "#define #{name} (#{value})" if module_scope?

              type = type_name(node.type || :float)
            end

            "#{computed_qualifier}#{type} #{name}#{size} = #{value}"
          end

          def computed_qualifier
            "const "
          end

          def emit_global_decl(node)
            return emit_computed_global(node) if computed_global?(node)

            prefix = global_qualifier(node)

            if node.initializer.is_a?(IR::ArrayLiteral)
              elem_type = type_name(node.element_type || :float)
              size = node.array_size || node.initializer.length
              elements = emit_array_literal(node.initializer, for_static_init: true)
              "#{prefix}#{elem_type} #{variable_name(node.name)}[#{size}] = #{elements}"
            else
              value = node.is_static ? emit_for_static_init(node.initializer, true) : emit(node.initializer)
              "#{prefix}#{type_name(node.type || :float)} #{variable_name(node.name)} = #{value}"
            end
          end

          def emit_multiple_assignment(node)
            if node.value.is_a?(IR::FuncCall)
              emit_multi_return_assignment(node, emit(node.value))
            elsif node.value.is_a?(IR::ArrayLiteral)
              emit_literal_assignment(node)
            else
              emit_indexed_assignment(node)
            end
          end

          private

          def computed_global?(node)
            !static_initializer?(node.initializer)
          end

          def vector_literal?(node)
            size = VECTOR_SIZES[node.name]
            return false unless size && [1, size].include?(node.args.length)

            node.args.none? { |arg| Builtins.vector_type?(arg.type) }
          end

          def emit_multi_return_assignment(node, value_code)
            func_name = function_name(node.value.name, origin: node.value.helper)
            temporary = next_temporary_name("result")
            lines = [emit_temporary_declaration("#{func_name}_result", temporary, value_code)]
            node.targets.each_with_index do |target, index|
              part = IR::FieldAccess.new(IR::VarRef.new(temporary), :"v#{index}", Array(node.value.type)[index])
              lines << "#{emit_multiple_assignment_target(target, node.declarations[index])} = #{emit_typed_argument(part, target.type)}"
            end
            lines.join(";\n#{indent}")
          end

          def emit_indexed_assignment(node)
            element_type = TypeShapes.element_type(node.value.type) if TypeShapes.array?(node.value.type)
            node.targets.each_with_index.map do |target, index|
              element = IR::ArrayIndex.new(node.value, IR::Literal.new(index, :int), element_type)
              "#{emit_multiple_assignment_target(target, node.declarations[index])} = #{emit_typed_argument(element, target.type)}"
            end.join(";\n#{indent}")
          end

          def emit_literal_assignment(node)
            temporaries = node.value.elements.zip(node.targets).map do |element, target|
              name = next_temporary_name("value")
              [name, emit_temporary_declaration(type_name(target.type || :float), name, emit_typed_argument(element, target.type))]
            end
            lines = temporaries.map(&:last)
            node.targets.each_with_index do |target, index|
              lines << "#{emit_multiple_assignment_target(target, node.declarations[index])} = #{temporaries[index].first}"
            end
            lines.join(";\n#{indent}")
          end

          def emit_multiple_assignment_target(target, declaration)
            declaration ? "#{type_name(target.type || :float)} #{variable_name(target.name)}" : variable_name(target.name)
          end

          def emit_temporary_declaration(type, name, value)
            "#{type} #{name} = #{value}"
          end
        end
      end
    end
  end
end
