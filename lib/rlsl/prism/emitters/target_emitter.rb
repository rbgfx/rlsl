# frozen_string_literal: true

require_relative "target_profile"

module RLSL
  module Prism
    module Emitters
      class TargetEmitter < BaseEmitter
        def visit_func_call(node)
          return super unless node.helper?

          name = function_name(node.name, origin: node.helper)
          arguments = node.args + uniform_arguments(node.uniforms)
          emit_named_call(name, arguments, receiver: node.receiver, expected_types: node.expected_arg_types)
        end

        protected

        def uniform_arguments(_uniforms)
          []
        end

        def uniform_reference
          IR::VarRef.new(:u, :uniforms)
        end

        def type_name(type)
          profile.type_map[type&.to_sym] || default_type_name
        end

        def emit_func_call(node)
          return node.array_length.to_s if node.array_length
          return emit(leading_components(node)) if truncating_constructor?(node)
          return emit_noise(node.args.first) if node.name.to_sym == :noise
          return emit_named_call("rlsl_#{node.name}_#{node.args.first.type}", node.args) if %i[fbm voronoi].include?(node.name.to_sym)
          return emit_named_call("rlsl_hsv", node.args, expected_types: node.expected_arg_types) if node.name.to_sym == :hsv

          resolved_call = emit_profile_call(node)
          return resolved_call if resolved_call

          name = node.name.to_sym
          return emit_modulo(*node.args, node.type) if name == :mod

          constructor_name = profile.vector_constructors[name] || profile.matrix_constructors[name]
          if constructor_name
            return emit_named_call(constructor_name, node.args, expected_types: Array.new(node.args.length, :float))
          end

          texture_call = emit_texture_call(name, node)
          return texture_call if texture_call

          math_function = profile.math_functions[name]
          return emit_named_call(math_function, node.args, expected_types: node.expected_arg_types) if math_function

          emit_named_call(name, node.args, receiver: node.receiver, expected_types: node.expected_arg_types)
        end

        def emit_binary_op(node)
          return emit_modulo(node.left, node.right, node.type) if node.operator == "%" && node.type != :int

          return emit_vector_equality(node) if vector_equality?(node)
          return emit_bitwise(node) if bitwise?(node)
          return emit_power(node) if node.operator == "**"
          return emit(matrix_product(node)) if matrix_quotient?(node)

          resolved_binary_op = emit_profile_binary_op(node)
          return resolved_binary_op if resolved_binary_op
          return emit_promoted_binary_op(node) if needs_float_promotion?(node)

          left = emit_with_precedence(node.left, node.operator, side: :left)
          right = emit_with_precedence(node.right, node.operator, side: :right)
          "#{left} #{node.operator} #{right}"
        end

        def emit_unary_op(node)
          return super unless node.operator == "-" && Builtins.matrix_type?(node.type) && target != :glsl

          "(#{emit(IR::BinaryOp.new('*', node.operand, IR::Literal.new(-1.0, :float), node.type))})"
        end

        # An integer literal gives the bits of a 32-bit integer, so 0xffffffff is -1.
        def emit_literal(node)
          return super unless unsigned_literal?(node)

          emit_signed_bits("#{node.value}u")
        end

        def emit_signed_bits(value)
          "#{type_name(:int)}(#{value})"
        end

        def unsigned_literal?(node)
          node.is_a?(IR::Literal) && node.type == :int && node.value.between?(2**31, 2**32 - 1)
        end

        def bitwise?(node)
          Builtins::BINARY_OPERATORS[node.operator] == :bitwise
        end

        # The targets disagree on the precedence of these operators.
        def emit_bitwise(node)
          left, right = [node.left, node.right].map { |operand| emit_with_precedence(operand, node.operator) }
          return emit_shift(left, node.operator, right) if %w[<< >>].include?(node.operator)

          "(#{left} #{node.operator} #{right})"
        end

        def emit_shift(value, operator, count)
          "(#{value} #{operator} #{count})"
        end

        def matrix_quotient?(node)
          node.operator == "/" && Builtins.matrix_type?(node.left.type) && target != :glsl
        end

        # Only GLSL divides a matrix by a scalar.
        def matrix_product(node)
          reciprocal = IR::BinaryOp.new("/", IR::Literal.new(1.0, :float), node.right, :float)
          IR::BinaryOp.new("*", node.left, IR::Parenthesized.new(reciprocal), node.type)
        end

        def emit_ternary(node)
          then_expr = emit_typed_argument(node.then_expr, node.type)
          else_expr = emit_typed_argument(node.else_expr, node.type)
          "(#{emit(node.condition)} ? #{then_expr} : #{else_expr})"
        end

        def emit_assignment(node)
          "#{emit(node.target)} = #{emit_typed_argument(node.value, node.target.type)}"
        end

        # C and WGSL cannot assign to a swizzle. The value is computed first
        # because it may read the components that change.
        def emit_swizzle_assignment(node)
          target = node.target
          value = next_temporary_name("value")
          assignments = target.field.each_char.zip(%w[x y z w]).map do |component, source|
            "#{emit(IR::FieldAccess.new(target.receiver, component))} = #{value}.#{source}"
          end
          [emit_temporary_declaration(type_name(target.type), value, emit(node.value)), *assignments].join(";\n#{indent}")
        end

        def swizzle_assignment?(node)
          node.target.is_a?(IR::FieldAccess) && Builtins.swizzle?(node.target.field)
        end

        def default_type_name
          profile.default_type_name
        end

        def emit_texture_call(name, node)
          return unless profile.texture_functions.key?(name)

          emit_named_call(profile.texture_functions[name], node.args, expected_types: node.expected_arg_types)
        end

        def emit_noise(point)
          return emit_named_call("rlsl_noise_#{point.type}", [point]) if Builtins.vector_type?(point.type)

          "rlsl_noise_vec2(#{profile.vector_constructors.fetch(:vec2)}(#{emit_float_operand(point)}, 0.0))"
        end

        def emit_named_call(name, args, receiver: nil, expected_types: [])
          rendered_args = []
          rendered_args << emit_typed_argument(receiver, expected_types.first) if receiver
          offset = receiver ? 1 : 0
          rendered_args.concat(args.each_with_index.map do |arg, index|
            emit_typed_argument(arg, expected_types[index + offset])
          end)
          "#{name}(#{rendered_args.join(', ')})"
        end

        def emit_typed_argument(node, expected_type)
          return emit_float_operand(node) if expected_type == :float
          return widen(node, expected_type) if Builtins.vector_type?(expected_type) && Builtins.scalar_type?(node.type)

          emit(node)
        end

        def widen(node, vector_type)
          "#{profile.vector_constructors.fetch(vector_type)}(#{emit_float_operand(node)})"
        end

        # Only GLSL shortens a vector with a constructor, as in vec3(v4).
        def truncating_constructor?(node)
          return false unless node.args.one? && target != :glsl

          size, argument_size = [node.name, node.args.first.type].map { |type| VECTOR_SIZES[type] }
          size && argument_size && argument_size > size
        end

        def leading_components(node)
          vector = IR::Parenthesized.new(node.args.first)
          IR::FieldAccess.new(vector, "xyzw"[0, VECTOR_SIZES.fetch(node.name)], node.name)
        end

        def emit_modulo(left, right, type)
          emit_named_call(modulo_function(type), [left, right], expected_types: [type, type])
        end

        def modulo_function(_type)
          "rlsl_mod"
        end

        # GPU targets leave pow undefined for a negative base, even with an
        # integer exponent, so integer exponents restore the sign separately.
        def emit_power(node)
          base = emit_typed_argument(node.left, node.type)
          power = emit_typed_argument(node.right, node.type)
          return "pow(#{base}, #{power})" unless node.right.type == :int

          exponent = integer_literal(node.right)
          if exponent&.between?(1, 4)
            return "(#{Array.new(exponent, emit_promoted_operand(node.left, '*', :right)).join(' * ')})"
          end

          magnitude = "pow(abs(#{base}), #{power})"
          return magnitude if exponent&.even?

          sign = "sign(#{base})"
          return "(#{magnitude} * #{sign})" if exponent

          one = emit_typed_argument(IR::Literal.new(1.0, :float), node.type)
          "(#{magnitude} * mix(#{one}, #{sign}, #{type_name(:float)}((#{emit(node.right)}) & 1)))"
        end

        def integer_literal(node)
          node = node.expression while node.is_a?(IR::Parenthesized)
          node.value if node.is_a?(IR::Literal) && node.type == :int
        end

        def vector_equality?(node)
          %w[== !=].include?(node.operator) && Builtins.vector_type?(node.left.type)
        end

        def emit_vector_equality(node)
          "(#{emit(node.left)} #{node.operator} #{emit(node.right)})"
        end

        def needs_float_promotion?(node)
          types = [node.left.type, node.right.type]
          return true if node.operator == "/" && types.all?(:int)

          types.include?(:int) && types.any? { |type| type == :float || Builtins.vector_type?(type) || Builtins.matrix_type?(type) }
        end

        def emit_promoted_binary_op(node)
          left = emit_promoted_operand(node.left, node.operator, :left)
          right = emit_promoted_operand(node.right, node.operator, :right)
          "#{left} #{node.operator} #{right}"
        end

        def emit_float_operand(node)
          return emit(node) unless node.type == :int
          return format_number(node.value.to_f, type: :float) if unsigned_literal?(node)

          "#{type_name(:float)}(#{emit(node)})"
        end

        def emit_promoted_operand(node, operator, side)
          return emit_float_operand(node) if node.type == :int

          emit_with_precedence(node, operator, side: side)
        end

        def emit_profile_call(node)
          return unless profile.call_resolver

          send(profile.call_resolver, node)
        end

        def emit_profile_binary_op(node)
          return unless profile.binary_op_resolver

          send(profile.binary_op_resolver, node)
        end

        def profile
          self.class::PROFILE
        end
      end
    end
  end
end
