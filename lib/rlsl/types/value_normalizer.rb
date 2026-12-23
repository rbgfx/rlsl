# frozen_string_literal: true

module RLSL
  module UniformTypes
    module ValueNormalizer
      def normalize_values(uniform_types, uniforms, shader_name: nil)
        uniform_types.each_with_object({}) do |(name, type), normalized|
          unless uniforms.key?(name)
            raise ArgumentError, missing_uniform_message(name, shader_name)
          end

          normalized[name] = normalize_value(type, uniforms[name], name: name, shader_name: shader_name)
        end
      end

      def normalize_value(type, value, name:, shader_name: nil)
        return value if type.nil?

        spec = fetch(type)
        raise UniformValueError, unsupported_runtime_type_message(type, shader_name) unless spec.runtime_supported?

        case spec.wrapper_kind
        when :float
          Float(value)
        when :int
          normalize_int(value, name: name, shader_name: shader_name)
        when :bool
          normalize_bool(value, name: name, shader_name: shader_name)
        when :vector
          normalize_vector(value, spec.vector_size, name: name, shader_name: shader_name)
        when :matrix
          normalize_matrix(value, spec.vector_size, name: name, shader_name: shader_name)
        when :texture
          normalize_texture(value, name: name, shader_name: shader_name)
        else
          raise UniformValueError, unsupported_runtime_type_message(type, shader_name)
        end
      rescue UniformValueError
        raise
      rescue TypeError, ArgumentError, RangeError
        raise UniformValueError, invalid_uniform_message(name, type, value, shader_name)
      end

      def normalize_bool(value, name:, shader_name: nil)
        return value if value == true || value == false
        return false if value == 0
        return true if value == 1

        raise UniformValueError, invalid_uniform_message(name, :bool, value, shader_name)
      end

      def normalize_int(value, name:, shader_name: nil)
        integer = Integer(value)
        return integer if (-2**31...2**31).cover?(integer)

        raise UniformValueError, invalid_uniform_message(name, :int, value, shader_name)
      end

      def normalize_vector(value, vector_size, name:, shader_name: nil)
        unless value.is_a?(Array) && value.length == vector_size
          raise UniformValueError, invalid_vector_message(name, vector_size, value, shader_name)
        end

        value.map { |component| Float(component) }
      end

      def normalize_matrix(value, size, name:, shader_name: nil)
        unless value.is_a?(Array) && value.length == size * size
          raise UniformValueError, invalid_uniform_message(name, "mat#{size}", value, shader_name)
        end

        value.map { |element| Float(element) }
      end

      # Returns the width, height, and RGBA bytes of an image such as Tessel::Image.
      def normalize_texture(value, name:, shader_name: nil)
        if %i[width height bytes].all? { |attribute| value.respond_to?(attribute) }
          width, height, bytes = value.width, value.height, value.bytes
          return [width, height, bytes] if texture_data?(width, height, bytes)
        end

        raise UniformValueError, "Invalid value for uniform #{name.inspect}#{shader_suffix(shader_name)}: " \
                                 "expected an image with a width, a height, and 4 bytes for each pixel, got #{value.class}"
      end

      private

      def texture_data?(width, height, bytes)
        [width, height].all? { |size| size.is_a?(Integer) && size.between?(1, 2**31 - 1) } &&
          bytes.is_a?(String) && bytes.bytesize == width * height * 4
      end

      def missing_uniform_message(name, shader_name)
        "Missing uniform #{name.inspect}#{shader_suffix(shader_name)}"
      end

      def invalid_uniform_message(name, type, value, shader_name)
        "Invalid value for uniform #{name.inspect}#{shader_suffix(shader_name)}: expected #{type}, got #{value.inspect}"
      end

      def invalid_vector_message(name, vector_size, value, shader_name)
        "Invalid value for uniform #{name.inspect}#{shader_suffix(shader_name)}: expected vec#{vector_size}, got #{value.inspect}"
      end

      def unsupported_runtime_type_message(type, shader_name)
        "Unsupported runtime uniform type #{type.inspect}#{shader_suffix(shader_name)}"
      end

      def shader_suffix(shader_name)
        shader_name ? " in #{shader_name}" : ""
      end
    end
  end
end
