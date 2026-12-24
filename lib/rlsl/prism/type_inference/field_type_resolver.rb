# frozen_string_literal: true

module RLSL
  module Prism
    class FieldTypeResolver
      def initialize(uniforms:)
        @uniforms = uniforms
      end

      def resolve(node)
        if node.receiver.type == :uniforms
          type = @uniforms[node.field.to_sym]
          return type if type

          raise SignatureError, "Unknown uniform field #{node.field.inspect}#{hint(node.field, @uniforms.keys)}"
        end

        if Builtins.single_component_field?(node.field)
          unless Builtins.valid_swizzle_for_type?(node.field, node.receiver.type)
            raise SignatureError, "Invalid component #{node.field.inspect} for #{node.receiver.type || :unknown}"
          end

          return :float
        end

        if Builtins.swizzle?(node.field)
          unless Builtins.valid_swizzle_for_type?(node.field, node.receiver.type)
            raise SignatureError, "Invalid swizzle #{node.field.inspect} for #{node.receiver.type || :unknown}"
          end

          return Builtins.swizzle_type(node.field)
        end

        raise SignatureError, "Unknown field #{node.field.inspect} for #{node.receiver.type || :unknown}" \
                              "#{hint(node.field, Builtins::FUNCTIONS.keys)}"
      end

      private

      def hint(name, candidates)
        ruby_hint = RubyHints::METHODS[name.to_sym]
        return " (#{ruby_hint})" if ruby_hint

        closest = Spelling.closest(name, candidates)
        " (did you mean #{closest}?)" if closest
      end
    end
  end
end
