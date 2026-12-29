# frozen_string_literal: true

module RLSL
  module Prism
    class ExpressionInferer
      # Native shaders can read what the C headers define.
      C_CONSTANT = /\A(?:M_(?!(?:PI|E)\z)|FLT_|DBL_|INT_|UINT_|HUGE_VALF\z)/

      def initialize(infer:, lookup:, constants:, call_type_resolver:, field_type_resolver:, collection_type_resolver:)
        @infer = infer
        @lookup = lookup
        @constants = constants
        @call_type_resolver = call_type_resolver
        @field_type_resolver = field_type_resolver
        @collection_type_resolver = collection_type_resolver
      end

      def infer_var_ref(node)
        node.type ||= @lookup.call(node.name)
        reject_unknown_global!(node.name) if node.global?
        reject_unknown_constant!(node.name) unless node.type
        node
      end

      def infer_literal(node)
        if node.type == :int && !node.value.between?(-2**31, 2**32 - 1)
          raise SignatureError, "#{node.value} does not fit in the 32 bits of an integer; write #{node.value}.0 for a float"
        end

        node
      end

      def infer_bool_literal(node)
        node.type = :bool
        node
      end

      def infer_binary_op(node)
        @infer.call(node.left)
        @infer.call(node.right)
        reject_operands!(node.operator, [node.left.type, node.right.type])

        node.type = Builtins.binary_op_result_type(
          node.operator,
          node.left.type,
          node.right.type
        )
        node
      end

      def infer_unary_op(node)
        @infer.call(node.operand)

        case node.operator.to_s
        when "-"
          reject_operands!("-", [node.operand.type])
          node.type = node.operand.type
        when "!"
          node.type = :bool
        when "~"
          raise SignatureError, "Cannot apply ~ to #{node.operand.type || :unknown}" unless node.operand.type == :int

          node.type = :int
        end
        node
      end

      def infer_func_call(node)
        node.args.each { |arg| @infer.call(arg) }
        @infer.call(node.receiver) if node.receiver

        node.type = node.array_length ? :int : @call_type_resolver.resolve(node)
        node
      end

      def infer_field_access(node)
        @infer.call(node.receiver)
        node.type = @field_type_resolver.resolve(node)
        node
      end

      def infer_swizzle(node)
        @infer.call(node.receiver)
        unless Builtins.valid_swizzle_for_type?(node.components, node.receiver.type)
          raise SignatureError, "Invalid swizzle #{node.components.inspect} for #{node.receiver.type || :unknown}"
        end

        node.type = Builtins.swizzle_type(node.components)
        node
      end

      def infer_parenthesized(node)
        @infer.call(node.expression)
        node.type = node.expression.type
        node
      end

      def infer_array_literal(node)
        node.elements.each { |element| @infer.call(element) }
        node.type = @collection_type_resolver.resolve_array_literal(node)
        node
      end

      def infer_array_index(node)
        @infer.call(node.array)
        @infer.call(node.index)
        node.type = @collection_type_resolver.resolve_array_index(node)
        node
      end

      private

      def reject_operands!(operator, types)
        return if %w[&& ||].include?(operator)
        # GLSL compares whole arrays.
        return if %w[== !=].include?(operator) && TypeShapes.array?(types.first) && types.uniq.one?

        hint = types.filter_map { |type| TypeShapes.misuse_hint(type) }.first
        raise SignatureError, "Cannot apply #{operator} to #{types.map { |type| (type || :unknown).to_s }.join(" and ")}; #{hint}" if hint
      end

      def reject_unknown_global!(name)
        return if @constants.include?(name)

        raise SignatureError, "Unknown global variable $#{name} (declare a uniform and read it as u.#{name})"
      end

      def reject_unknown_constant!(name)
        return unless name.match?(/\A[A-Z]/)
        return if @constants.include?(name) || name.match?(C_CONSTANT)

        closest = Spelling.closest(name, @constants.grep(/\A[A-Z]/) + %i[PI TAU])
        hint = RubyHints::CONSTANTS[name] || (closest && "did you mean #{closest}?")
        hint ||= "define it in the shader or its helpers, or declare a uniform"
        raise SignatureError, "Unknown constant #{name} (#{hint})"
      end
    end
  end
end
