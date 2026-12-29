# frozen_string_literal: true

module RLSL
  module Prism
    class DefinitionInferer
      def initialize(infer:, lookup:, register:, constants:, collection_type_resolver:)
        @infer = infer
        @lookup = lookup
        @register = register
        @constants = constants
        @declared = Set.new
        @collection_type_resolver = collection_type_resolver
      end

      def infer_var_decl(node)
        @infer.call(node.initializer) if node.initializer
        node.initializer.is_a?(IR::ArrayLiteral) ? reject_mixed!(node.initializer) : reject_whole!(node.name, node.initializer)
        node.type ||= node.initializer&.type
        @register.call(node.name, node.type) if node.type
        node
      end

      def infer_assignment(node)
        @infer.call(node.target)
        reject_matrix_element!(node.target)
        @infer.call(node.value)
        reject_whole!(target_name(node.target), node.value)
        existing_type = node.target.is_a?(IR::VarRef) ? @lookup.call(node.target.name) : node.target.type
        if existing_type && node.value.type && !compatible_assignment?(existing_type, node.value.type)
          raise SignatureError,
                "Cannot assign #{node.value.type} to #{target_name(node.target)} (#{existing_type})" \
                "#{float_hint(node.target) if [existing_type, node.value.type] == %i[int float]}"
        end

        node.target.type ||= node.value.type
        @register.call(node.target.name, node.value.type) if node.target.is_a?(IR::VarRef) && !existing_type
        node.type = node.value.type
        node
      end

      def infer_global_decl(node)
        @infer.call(node.initializer) if node.initializer
        reject_mixed!(node.initializer)
        node.type ||= @collection_type_resolver.resolve_global_decl(node)
        if @declared.include?(node.name) && @lookup.call(node.name)
          raise SignatureError, "Cannot assign #{'$' unless node.is_const}#{node.name} again; use a local variable"
        end

        @declared << node.name
        @register.call(node.name, node.type) if node.type
        @constants << node.name
        node
      end

      def infer_multiple_assignment(node)
        @infer.call(node.value)
        @collection_type_resolver.assign_multiple_targets(node)
        node.type = nil
        node
      end

      private

      def reject_matrix_element!(target)
        while target.is_a?(IR::ArrayIndex) || target.is_a?(IR::FieldAccess)
          target = target.is_a?(IR::ArrayIndex) ? target.array : target.receiver
          next unless Builtins.matrix_type?(target.type)

          raise SignatureError, "Cannot assign to an element of #{target_name(target)} (#{target.type}); build a new matrix"
        end
      end

      def float_hint(target)
        "; start it as a float, as in #{target.name} = 0.0" if target.is_a?(IR::VarRef)
      end

      # Only a helper can return values of different types together.
      def reject_mixed!(value)
        return unless value&.type.is_a?(IR::TupleType) && value.is_a?(IR::ArrayLiteral)

        raise SignatureError, "Array elements have incompatible types: #{value.type.types.uniq.join(', ')}"
      end

      # Arrays have a fixed size on every target, and most cannot copy them.
      def reject_whole!(name, value)
        type = value&.type
        if type == :uniforms || type.is_a?(Array) || type.is_a?(IR::TupleType)
          raise SignatureError, "Cannot assign #{type} to #{name}; #{TypeShapes.misuse_hint(type)}"
        end
        return unless TypeShapes.array?(type)

        raise SignatureError,
              "Cannot assign an array to #{name}; create it once, outside of a conditional, and assign its elements"
      end

      def target_name(target)
        case target
        when IR::FieldAccess then "#{target_name(target.receiver)}.#{target.field}"
        when IR::ArrayIndex then "#{target_name(target.array)}[]"
        else target.name
        end
      end

      def compatible_assignment?(target_type, value_type)
        target_type == value_type || (target_type == :float && value_type == :int)
      end
    end
  end
end
