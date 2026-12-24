# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class BaseEmitter
        module ExpressionEmission
          def emit_var_decl(node)
            type = type_name(node.type || :float)
            name = variable_name(node.name)
            return "#{type} #{name}" unless node.initializer

            if node.initializer.is_a?(IR::ArrayLiteral)
              value = emit(node.initializer)
              element_type = type_name(TypeShapes.element_type(node.type) || :float)
              return "#{element_type} #{name}[#{node.initializer.elements.length}] = #{value}"
            end

            value = emit(node.initializer)
            "#{type} #{name} = #{value}"
          end

          def emit_var_ref(node)
            variable_name(node.name)
          end

          def emit_literal(node)
            format_number(node.value, type: node.type)
          end

          def emit_bool_literal(node)
            node.value.to_s
          end

          def emit_binary_op(node)
            left = emit_with_precedence(node.left, node.operator, side: :left)
            right = emit_with_precedence(node.right, node.operator, side: :right)
            "#{left} #{node.operator} #{right}"
          end

          def emit_unary_op(node)
            operand = emit(node.operand)
            operand = "(#{operand})" if node.operand.is_a?(IR::BinaryOp) ||
                                        node.operand.is_a?(IR::Ternary) ||
                                        node.operand.is_a?(IR::UnaryOp) ||
                                        operand.start_with?("-")
            "#{node.operator}#{operand}"
          end

          def emit_func_call(node)
            func_name = function_name(node.name)
            args = node.args.map { |arg| emit(arg) }.join(", ")

            if node.receiver
              receiver = emit(node.receiver)
              "#{func_name}(#{receiver}, #{args})"
            else
              "#{func_name}(#{args})"
            end
          end

          def emit_field_access(node)
            field = node.receiver.type == :uniforms ? ReservedNames.escape(node.field, target) : component_names(node.field)
            "#{emit(node.receiver)}.#{field}"
          end

          def emit_swizzle(node)
            "#{emit(node.receiver)}.#{component_names(node.components)}"
          end

          def component_names(field)
            field
          end

          def emit_ternary(node)
            "(#{emit(node.condition)} ? #{emit(node.then_expr)} : #{emit(node.else_expr)})"
          end

          def emit_assignment(node)
            "#{emit(node.target)} = #{emit(node.value)}"
          end

          def emit_constant(node)
            case node.name
            when :PI
              "3.14159265358979323846"
            when :TAU
              "6.28318530717958647692"
            else
              node.name.to_s
            end
          end

          def emit_parenthesized(node)
            "(#{emit(node.expression)})"
          end

          def emit_array_index(node)
            "#{emit(node.array)}[#{emit_index(node.index)}]"
          end

          def emit_index(index)
            return index.value.to_i.to_s if index.is_a?(IR::Literal) && index.value.to_i == index.value

            emit(index)
          end

          def emit_typed_argument(node, _expected_type)
            emit(node)
          end
        end
      end
    end
  end
end
