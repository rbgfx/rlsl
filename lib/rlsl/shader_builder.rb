# frozen_string_literal: true

require_relative "shader_builder/shader_definition"
require_relative "shader_builder/build_service"
require_relative "shader_builder/source_resolver"
require_relative "shader_builder/native_extension_compiler"

module RLSL
  class ShaderBuilder
    attr_reader :name

    def initialize(name, definition = ShaderDefinition.new)
      @name = RLSL.validate_shader_name!(name)
      @definition = definition
    end

    def uniforms(&block)
      if block_given?
        ctx = UniformContext.new
        ctx.instance_eval(&block)
        update_definition(@definition.with_uniforms(ctx.uniforms))
      else
        @definition.uniforms
      end
    end

    def uniform_types
      @definition.uniforms
    end

    def helpers(mode = :ruby, &block)
      raise ArgumentError, "helpers requires a block" unless block

      resolved_mode = mode.to_sym
      raise ArgumentError, "helpers mode must be :c or :ruby" unless %i[c ruby].include?(resolved_mode)

      if resolved_mode == :ruby
        source_unit = Prism::SourceExtractor.new.extract_unit(block)
        update_definition(@definition.with_helpers(mode: :ruby_source, block: -> { source_unit }))
      else
        update_definition(@definition.with_helpers(mode: :c, block: block))
      end
    end

    def helpers_source(source)
      update_definition(@definition.with_helpers(mode: :ruby_source, block: -> { source.to_s }))
    end

    def functions(&block)
      ctx = FunctionContext.new
      ctx.instance_eval(&block)
      update_definition(@definition.with_custom_functions(ctx.functions))
    end

    def fragment(mode = :auto, &block)
      raise ArgumentError, "fragment requires a block" unless block

      resolved_mode = if mode == :auto
                        block.parameters.empty? ? :c : :ruby
                      else
                        mode.to_sym
                      end
      unless %i[c ruby].include?(resolved_mode)
        raise ArgumentError, "fragment mode must be :c or :ruby"
      end

      if resolved_mode == :ruby
        source_unit = Prism::SourceExtractor.new.extract_unit(block)
        update_definition(@definition.with_fragment(mode: :ruby_source, block: -> { source_unit }))
      else
        update_definition(@definition.with_fragment(mode: :c, block: block))
      end
    end

    def fragment_source(source)
      update_definition(@definition.with_fragment(mode: :ruby_source, block: -> { source.to_s }))
    end

    def compile_and_load
      build_service.compile_and_load
    end

    def build_metal_shader
      build_service.build_metal_shader
    end

    def build_wgsl_shader
      build_service.build_wgsl_shader
    end

    def build_glsl_shader(version: "450")
      build_service.build_glsl_shader(version: version)
    end

    def build_glsl_functions(textures: {})
      build_service.build_glsl_functions(textures: textures)
    end

    def transpile_fragment(target)
      build_service.transpile_fragment(target)
    end

    def transpile_helpers(target)
      build_service.transpile_helpers(target)
    end

    private

    def build_service
      @build_service ||= BuildService.new(@name, @definition)
    end

    def update_definition(definition)
      @definition = definition
      @build_service = nil
    end
  end
end
