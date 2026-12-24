# frozen_string_literal: true

require_relative "../types"
require_relative "ir/traversal"
require_relative "type_inference/type_shapes"

module RLSL
  module Prism
    class TargetCapabilityError < RLSL::Error; end

    class TargetCapabilityValidator
      include TypeShapes

      def validate!(node, target)
        @target = target.to_sym
        IR::Traversal.each(node) do |current|
          validate_node!(current)
        rescue RLSL::Error => error
          error.with_source_location(current.location)
          raise
        end
        node
      end

      private

      attr_reader :target

      def validate_node!(node)
        return if node.nil?

        validate_type!(node.type, context: node.class.name.split("::").last)

        case node
        when IR::FuncCall
          validate_builtin!(node)
        when IR::BinaryOp
          validate_matrix_operation!(node) unless target == :glsl
          [node.left, node.right].each { |operand| validate_condition!(operand) } if %w[&& ||].include?(node.operator)
        when IR::UnaryOp
          validate_condition!(node.operand) if node.operator == "!"
        when IR::IfStatement, IR::Ternary, IR::WhileLoop
          validate_condition!(node.condition)
        when IR::FunctionDefinition
          validate_type!(node.return_type, context: "function #{node.name} return")
          node.param_types.each_value do |type|
            validate_type!(type, context: "function #{node.name} parameter")
          end
        when IR::GlobalDecl
          validate_type!(node.element_type, context: "global #{node.name} element")
        end
      end

      # C and MSL accept numbers, where 0 is false.
      def validate_condition!(condition)
        type = condition.type
        return if type.nil? || type == :bool
        return if %i[c msl].include?(target) && Builtins.scalar_type?(type)

        raise TargetCapabilityError.new("A condition must be true or false, got #{type}; compare it, as in x > 0.0")
                                   .with_source_location(condition.location)
      end

      def validate_builtin!(node)
        return if node.helper? || node.array_length || !Builtins.function?(node.name)

        unless Builtins.supported_on_target?(node.name, target)
          raise TargetCapabilityError, "Builtin #{node.name} is not supported on #{target.to_s.upcase}"
        end

        validate_vector_constructor!(node) if Builtins.vector_type?(node.name)
        validate_matrix_constructor!(node) if Builtins.matrix_type?(node.name) && target != :glsl

        Builtins.explicit_types(node.name).each do |type|
          validate_type!(type, context: "builtin #{node.name}")
        end

        validate_c_builtin_overload!(node) if target == :c
      end

      def validate_matrix_operation!(node)
        left, right = [node.left.type, node.right.type].map { |type| Builtins.matrix_type?(type) }
        return unless left || right
        return if node.operator == "*" || (node.operator == "/" && !right)
        return if %w[+ -].include?(node.operator) && left && right

        raise TargetCapabilityError,
              "#{node.left.type} #{node.operator} #{node.right.type} is not supported on #{target.to_s.upcase}"
      end

      def validate_matrix_constructor!(node)
        column = Builtins.matrix_vector_result(node.name)
        size = Builtins::SwizzleRules::VECTOR_SIZES.fetch(column)
        types = node.args.map(&:type)
        return if types == [node.name] || types == [column] * size
        return if types.all? { |type| Builtins.scalar_type?(type) } && [1, size * size].include?(types.length)

        raise TargetCapabilityError,
              "#{node.name}(#{types.join(', ')}) is not supported on #{target.to_s.upcase}; " \
              "pass one scalar, #{size * size} scalars, or #{size} #{column} columns"
      end

      def validate_vector_constructor!(node)
        types = node.args.map(&:type)
        return unless types.all? { |type| type == :bool || Builtins.scalar_type?(type) || Builtins.vector_type?(type) }

        sizes = Builtins::SwizzleRules::VECTOR_SIZES
        size = sizes.fetch(node.name)
        components = types.sum { |type| sizes.fetch(type, 1) }
        return if components == size
        return if types.one? && (components > size || !Builtins.vector_type?(types.first))
        # GLSL drops the extra components of the last argument.
        return if target == :glsl && components > size && components - sizes.fetch(types.last, 1) < size

        raise TargetCapabilityError, "#{node.name}(#{types.join(', ')}) has #{components} components instead of #{size}"
      end

      def validate_c_builtin_overload!(node)
        vector_types = node.args.map(&:type).select { |type| Builtins.vector_type?(type) }
        if %i[length normalize dot distance].include?(node.name.to_sym) && vector_types.empty?
          raise TargetCapabilityError, "Builtin #{node.name} requires vector arguments on C"
        end

        return unless %i[reflect refract].include?(node.name.to_sym)
        return if vector_types.length == 2 && vector_types.uniq.one?

        raise TargetCapabilityError, "Builtin #{node.name} requires two vectors of the same size on C"
      end

      def validate_type!(type, context:)
        return if type.nil?

        if TypeShapes.array?(type)
          validate_type!(TypeShapes.element_type(type), context: "#{context} array element")
          return
        end

        if type.is_a?(Array)
          type.each { |element_type| validate_type!(element_type, context: "#{context} tuple element") }
          return
        end

        if type.is_a?(IR::TupleType)
          type.types.each { |element_type| validate_type!(element_type, context: "#{context} tuple element") }
          return
        end

        return unless uniform_type_symbol?(type)

        return if RLSL::UniformTypes.fetch(type).target_supported?(target)

        raise TargetCapabilityError,
              "Unsupported #{target.to_s.upcase} type #{type.inspect} in #{context}"
      end

      def uniform_type_symbol?(type)
        type.is_a?(Symbol) && RLSL::UniformTypes.supported?(type)
      end
    end
  end
end
