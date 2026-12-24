# frozen_string_literal: true

module RLSL
  module Prism
    class CollectionTypeResolver
      include TypeShapes

      def initialize(type_environment:, custom_functions:, register:)
        @type_environment = type_environment
        @custom_functions = custom_functions
        @register = register
      end

      def resolve_array_literal(node)
        element_types = node.elements.map(&:type)
        element_type = element_types.empty? ? :float : Builtins.common_type(element_types)
        return IR::TupleType.new(*element_types) unless element_type

        raise SignatureError, "Nested arrays are not supported; use one array and compute the index" if TypeShapes.array?(element_type)

        TypeShapes.array(element_type, node.elements.length)
      end

      def resolve_array_index(node)
        array_type = node.array.type
        validate_index!(array_type, node.index)
        return Builtins.matrix_vector_result(array_type) if Builtins.matrix_type?(array_type)
        return TypeShapes.element_type(array_type) if TypeShapes.array?(array_type)
        return @type_environment.array_element_type(node.array.name) || :float if node.array.is_a?(IR::VarRef)

        :float
      end

      def resolve_global_decl(node)
        if node.initializer.is_a?(IR::ArrayLiteral)
          node.array_size ||= node.initializer.elements.length
          node.element_type ||= TypeShapes.element_type(node.initializer.type)
          return TypeShapes.array(node.element_type, node.array_size)
        end

        node.initializer&.type
      end

      def assign_multiple_targets(node)
        value_type = node.value.type
        return assign_tuple_targets(node, node.value.elements.map(&:type)) if node.value.is_a?(IR::ArrayLiteral)
        return assign_tuple_targets(node, value_type.types) if value_type.is_a?(IR::TupleType)
        return assign_array_targets(node, TypeShapes.element_type(value_type)) if TypeShapes.array?(value_type)
        return assign_custom_targets(node, @custom_functions[node.value.name]) if custom_multi_return?(node.value)
        return unless value_type

        raise SignatureError,
              "Cannot split #{value_type} into #{node.targets.length} variables; assign its components, as in x, y = p.x, p.y"
      end

      private

      def validate_index!(type, index)
        raise SignatureError, "Cannot index #{type}" if type == :bool || Builtins.scalar_type?(type)

        hint = TypeShapes.misuse_hint(type) unless TypeShapes.array?(type)
        raise SignatureError, "Cannot index #{type}; #{hint}" if hint

        if index.is_a?(IR::Literal) && index.value.to_i == index.value
          count = TypeShapes.array?(type) ? type.element_count : Builtins::SwizzleRules::VECTOR_SIZES[Builtins.matrix_vector_result(type) || type]
          return if count.nil? || index.value.between?(0, count - 1)

          raise SignatureError, "Index #{index.value} is outside #{TypeShapes.array?(type) ? "an array of #{count} elements" : "a #{type}"}"
        end
        return if [nil, :int].include?(index.type)

        raise SignatureError, "Index must be an integer, got #{index.type}; write int(...) around it, also after a division"
      end

      def assign_tuple_targets(node, types)
        validate_target_count!(node.targets, types.length)
        node.targets.each_with_index do |target, index|
          assign_target(node, target, index, types[index])
        end
      end

      def assign_array_targets(node, type)
        count = node.value.type.element_count
        validate_target_count!(node.targets, count) if count
        node.targets.each_with_index do |target, index|
          assign_target(node, target, index, type)
        end
      end

      def assign_custom_targets(node, signature)
        returns = signature[:returns]
        return unless returns.is_a?(Array)

        assign_tuple_targets(node, returns)
      end

      def assign_target(node, target, index, type)
        if TypeShapes.array?(type) || type.is_a?(IR::TupleType)
          raise SignatureError, "Cannot assign #{type} to #{target.name}; multiple assignment needs single values"
        end

        existing_type = @type_environment.lookup(target.name) unless node.declarations[index]
        if existing_type
          unless compatible_assignment?(existing_type, type)
            raise SignatureError, "Cannot assign #{type} to #{target.name} (#{existing_type})"
          end

          target.type = existing_type
          return
        end

        target.type = type
        @register.call(target.name, type)
      end

      def validate_target_count!(targets, value_count)
        return if targets.length == value_count

        raise SignatureError, "Multiple assignment has #{targets.length} targets for #{value_count} values"
      end

      def compatible_assignment?(target_type, value_type)
        target_type == value_type || (target_type == :float && value_type == :int)
      end

      def custom_multi_return?(value)
        value.is_a?(IR::FuncCall) && @custom_functions.key?(value.name)
      end
    end
  end
end
