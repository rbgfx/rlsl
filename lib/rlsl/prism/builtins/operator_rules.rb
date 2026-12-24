# frozen_string_literal: true

module RLSL
  module Prism
    module Builtins
      module OperatorRules
        BINARY_OPERATORS = {
          "+" => :arithmetic,
          "-" => :arithmetic,
          "*" => :arithmetic,
          "/" => :arithmetic,
          "%" => :arithmetic,
          "**" => :power,

          "&" => :bitwise,
          "|" => :bitwise,
          "^" => :bitwise,
          "<<" => :bitwise,
          ">>" => :bitwise,

          "==" => :comparison,
          "!=" => :comparison,
          "<" => :comparison,
          ">" => :comparison,
          "<=" => :comparison,
          ">=" => :comparison,

          "&&" => :logical,
          "||" => :logical
        }.freeze

        UNARY_OPERATORS = {
          "-" => :negate,
          "!" => :not,
          "~" => :bitwise_not
        }.freeze

        module_function

        def binary_operator?(op)
          BINARY_OPERATORS.key?(op.to_s)
        end

        def unary_operator?(op)
          UNARY_OPERATORS.key?(op.to_s)
        end

        def binary_op_result_type(op, left_type, right_type)
          op_kind = BINARY_OPERATORS[op.to_s]
          validate_operand_shapes!(op, left_type, right_type)

          case op_kind
          when :comparison, :logical
            :bool
          when :power
            power_result_type(left_type, right_type)
          when :bitwise
            return :int if left_type == :int && right_type == :int

            raise SignatureError, "Cannot apply #{op} to #{left_type || :unknown} and #{right_type || :unknown}; both must be integers"
          when :arithmetic
            if matrix_type?(left_type) && vector_type?(right_type)
              matrix_vector_result(left_type)
            elsif vector_type?(left_type) && matrix_type?(right_type)
              matrix_vector_result(right_type)
            elsif matrix_type?(left_type) && matrix_type?(right_type)
              left_type
            elsif matrix_type?(left_type) && scalar_type?(right_type)
              left_type
            elsif scalar_type?(left_type) && matrix_type?(right_type)
              right_type
            elsif vector_type?(left_type) && vector_type?(right_type)
              left_type
            elsif vector_type?(left_type) && scalar_type?(right_type)
              left_type
            elsif scalar_type?(left_type) && vector_type?(right_type)
              right_type
            else
              scalar_arithmetic_result_type(op, left_type, right_type)
            end
          end
        end

        def vector_type?(type)
          %i[vec2 vec3 vec4].include?(type)
        end

        def matrix_type?(type)
          %i[mat2 mat3 mat4].include?(type)
        end

        def scalar_type?(type)
          %i[float int].include?(type)
        end

        def common_type(types)
          types = Array(types).compact.uniq
          return types.first if types.length == 1
          return :float if types.length == 2 && (types - %i[float int]).empty?

          nil
        end

        def scalar_arithmetic_result_type(op, left_type, right_type)
          if [left_type, right_type].include?(:bool) && [left_type, right_type].any? { |type| vector_type?(type) || matrix_type?(type) }
            raise SignatureError, "Cannot apply #{op} to #{left_type} and #{right_type}; write float(...) around the condition"
          end
          return :float unless scalar_type?(left_type) && scalar_type?(right_type)
          return :float if op.to_s == "/"
          return :int if left_type == :int && right_type == :int

          :float
        end

        def power_result_type(base_type, exponent_type)
          return base_type if vector_type?(base_type) && (scalar_type?(exponent_type) || exponent_type == base_type)
          return :float if scalar_type?(base_type) && scalar_type?(exponent_type)

          raise SignatureError, "Cannot raise #{base_type || :unknown} to the power of #{exponent_type || :unknown}"
        end

        def matrix_vector_result(matrix_type)
          case matrix_type
          when :mat2 then :vec2
          when :mat3 then :vec3
          when :mat4 then :vec4
          end
        end

        def validate_operand_shapes!(op, left_type, right_type)
          if vector_type?(left_type) && vector_type?(right_type) && left_type != right_type
            raise SignatureError, "Vector size mismatch for #{op}: #{left_type} and #{right_type}"
          end

          validate_comparison!(op, left_type, right_type) if BINARY_OPERATORS[op.to_s] == :comparison
          validate_matrix_operands!(op, left_type, right_type)

          if matrix_type?(left_type) && vector_type?(right_type) && matrix_vector_result(left_type) != right_type
            raise SignatureError, "Matrix/vector size mismatch for #{op}: #{left_type} and #{right_type}"
          end

          return unless vector_type?(left_type) && matrix_type?(right_type)
          return if left_type == matrix_vector_result(right_type)

          raise SignatureError, "Vector/matrix size mismatch for #{op}: #{left_type} and #{right_type}"
        end

        def validate_matrix_operands!(op, left_type, right_type)
          matrices = [left_type, right_type].count { |type| matrix_type?(type) }
          return if matrices.zero? || (matrices == 1 && op.to_s == "*")
          return if op.to_s != "%" && (left_type == right_type || scalar_type?(left_type) || scalar_type?(right_type))

          raise SignatureError, "Cannot apply #{op} to #{left_type || :unknown} and #{right_type || :unknown}"
        end

        def validate_comparison!(op, left_type, right_type)
          return if [left_type, right_type].none? { |type| vector_type?(type) || matrix_type?(type) }
          return if %w[== !=].include?(op.to_s) && left_type == right_type

          raise SignatureError, "Cannot compare #{left_type} and #{right_type} with #{op}"
        end
      end
    end
  end
end
