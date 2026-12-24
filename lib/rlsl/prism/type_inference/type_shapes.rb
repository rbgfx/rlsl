# frozen_string_literal: true

module RLSL
  module Prism
    module TypeShapes
      ArrayType = Struct.new(:element_type, :element_count) do
        def to_sym
          :"array_#{element_type}"
        end

        def to_s
          to_sym.to_s
        end
      end

      module_function

      def array(element_type, length = nil)
        ArrayType.new(element_type, length)
      end

      def array?(type)
        type.is_a?(ArrayType)
      end

      def element_type(type)
        return type.element_type if array?(type)

        nil
      end

      # What to write instead of a type that is no single value: an array, the
      # uniforms, a texture, or several returned values. Other types give nil.
      def misuse_hint(type)
        case type
        when ArrayType then "use its elements, as in a[0]"
        when Array, IR::TupleType then "assign the values first, as in a, b = f(x)"
        when :uniforms then "read one of them, as in u.time"
        when :sampler2D then "read it with texture"
        end
      end
    end
  end
end
