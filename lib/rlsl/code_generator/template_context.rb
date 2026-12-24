# frozen_string_literal: true

module RLSL
  class CodeGenerator
    class TemplateContext
      attr_reader :name, :extension_name

      def initialize(name:, uniforms:, helpers_block:, fragment_block:, extension_name: name)
        @name = RLSL.validate_shader_name!(name)
        @extension_name = RLSL.validate_identifier!(extension_name, context: "extension name")
        @uniforms = uniforms
        @helpers_block = helpers_block
        @fragment_block = fragment_block
      end

      def render_arity
        3 + @uniforms.size
      end

      def helpers_code
        return "" unless @helpers_block

        @helpers_code ||= @helpers_block.call.to_s
      end

      def fragment_code
        return "" unless @fragment_block

        @fragment_code ||= @fragment_block.call.to_s
      end

      def uniform_entries
        @uniform_entries ||= @uniforms.map do |uniform_name, type|
          [ReservedNames.escape(uniform_name, :c), UniformTypes.compiled_spec(type)]
        end
      end

      def textures?
        uniform_entries.any? { |_name, spec| spec.wrapper_kind == :texture }
      end

      def uniform_arguments
        uniform_entries.each_with_index.map do |(uniform_name, _spec), index|
          "VALUE rb_uniform_#{uniform_name} = argv[#{index + 3}];"
        end.join("\n")
      end
    end
  end
end
