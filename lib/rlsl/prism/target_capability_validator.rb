# frozen_string_literal: true

require "set"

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
        validate_recursion!(node)
        node
      end

      private

      attr_reader :target

      def validate_node!(node)
        return if node.nil?

        validate_type!(node.type, context: node_name(node.class))

        case node
        when IR::FuncCall
          validate_builtin!(node)
        when IR::BinaryOp
          validate_matrix_operation!(node) unless target == :glsl
          validate_operands!(node.operator, [node.left, node.right])
          [node.left, node.right].each { |operand| validate_condition!(operand) } if %w[&& ||].include?(node.operator)
        when IR::UnaryOp
          validate_condition!(node.operand) if node.operator == "!"
          validate_operands!(node.operator, [node.operand])
        when IR::VarDecl
          validate_texture_variable!(node)
        when IR::ArrayIndex
          raise TargetCapabilityError, "Assign the array to a variable before you read an element" if node.array.is_a?(IR::ArrayLiteral)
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

      def node_name(node_class)
        @node_names ||= {}
        @node_names[node_class] ||= node_class.name.split("::").last
      end

      # C and MSL accept numbers, where 0 is false.
      def validate_condition!(condition)
        type = condition.type
        return if type.nil? || type == :bool
        return if %i[c msl].include?(target) && Builtins.scalar_type?(type)

        raise TargetCapabilityError.new("A condition must be true or false, got #{type}; compare it, as in x > 0.0")
                                   .with_source_location(condition.location)
      end

      # C and MSL calculate with true as 1 and false as 0.
      def validate_operands!(operator, operands)
        return if %w[&& || !].include?(operator)

        types = operands.map(&:type)
        equality = %w[== !=].include?(operator)
        if TypeShapes.array?(types.first) && target != :glsl
          raise TargetCapabilityError, "Cannot compare whole arrays on #{target.to_s.upcase}; compare their elements"
        end
        return if %i[c msl].include?(target) || types.include?(nil) || !types.include?(:bool)
        return if equality && types.uniq.one?

        raise TargetCapabilityError, "Cannot apply #{operator} to #{types.join(" and ")}; write float(...) around the condition"
      end

      def validate_texture_variable!(node)
        return unless node.type == :sampler2D && %i[glsl wgsl].include?(target)

        raise TargetCapabilityError, "Cannot assign a texture to #{node.name}; pass the uniform to texture directly"
      end

      # C and MSL let a function call itself, but not two functions each other.
      def validate_recursion!(node)
        functions = IR::Traversal.each(node).grep(IR::FunctionDefinition)
        calls = functions.to_h { |function| [function.name, IR::Traversal.each(function.body).grep(IR::FuncCall).map(&:name).uniq] }
        functions.each do |function|
          callees = calls.fetch(function.name)
          callees -= [function.name] if %i[c msl].include?(target)
          next unless reachable(callees, calls).include?(function.name)

          raise TargetCapabilityError.new("Function #{function.name} calls itself; write a loop")
                                     .with_source_location(function.location)
        end
      end

      def reachable(names, calls)
        found = names.to_set
        pending = names.dup
        while (name = pending.pop)
          calls.fetch(name, []).each { |callee| pending << callee if found.add?(callee) }
        end
        found
      end

      def validate_builtin!(node)
        return if node.helper? || node.array_length || !Builtins.function?(node.name)

        unless Builtins.supported_on_target?(node.name, target)
          raise TargetCapabilityError, "Builtin #{node.name} is not supported on #{target.to_s.upcase}"
        end

        validate_vector_constructor!(node) if Builtins.vector_type?(node.name)
        validate_matrix_constructor!(node) if Builtins.matrix_type?(node.name)

        Builtins.explicit_types(node.name).each do |type|
          validate_type!(type, context: "builtin #{node.name}")
        end

        validate_geometry_builtin!(node)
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
        return validate_component_count!(node, size * size) if target == :glsl
        return if types.all? { |type| Builtins.scalar_type?(type) } && [1, size * size].include?(types.length)

        raise TargetCapabilityError,
              "#{node.name}(#{types.join(', ')}) is not supported on #{target.to_s.upcase}; " \
              "pass one scalar, #{size * size} scalars, or #{size} #{column} columns"
      end

      def validate_vector_constructor!(node)
        types = node.args.map(&:type)
        if target == :wgsl && types.include?(:bool)
          raise TargetCapabilityError, "#{node.name}(#{types.join(', ')}) is not supported on WGSL; write float(...) around the condition"
        end
        if target != :glsl && types.any? { |type| Builtins.matrix_type?(type) }
          raise TargetCapabilityError, "#{node.name}(#{types.join(', ')}) is not supported on #{target.to_s.upcase}; pass a column, as in m[0]"
        end

        validate_component_count!(node, Builtins::SwizzleRules::VECTOR_SIZES.fetch(node.name))
      end

      def validate_component_count!(node, size)
        types = node.args.map(&:type)
        return unless types.all? { |type| type == :bool || Builtins.scalar_type?(type) || Builtins.vector_type?(type) }

        sizes = Builtins::SwizzleRules::VECTOR_SIZES
        components = types.sum { |type| sizes.fetch(type, 1) }
        return if components == size
        return if types.one? && (components > size || !Builtins.vector_type?(types.first))
        # GLSL drops the extra components of the last argument.
        return if target == :glsl && components > size && components - sizes.fetch(types.last, 1) < size

        raise TargetCapabilityError, "#{node.name}(#{types.join(', ')}) has #{components} components instead of #{size}"
      end

      # The number of vectors of one size that these functions start with.
      GEOMETRY_VECTORS = { length: 1, normalize: 1, dot: 2, distance: 2, reflect: 2, refract: 2 }.freeze
      FLOAT_GEOMETRY = { glsl: GEOMETRY_VECTORS.keys, wgsl: %i[length distance] }.freeze

      def validate_geometry_builtin!(node)
        count = GEOMETRY_VECTORS[node.name.to_sym]
        return unless count

        types = node.args.first(count).map { |argument| argument.type == :int ? :float : argument.type }
        return if types.include?(nil)
        return if types.uniq.one? && Builtins.vector_type?(types.first)
        return if types.all?(:float) && FLOAT_GEOMETRY.fetch(target, []).include?(node.name.to_sym)

        needed = types.uniq.one? ? "vector arguments" : "two vectors of the same size"
        raise TargetCapabilityError, "Builtin #{node.name} requires #{needed} on #{target.to_s.upcase}, got #{types.join(' and ')}"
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
