# frozen_string_literal: true

module RLSL
  class ShaderBuilder
    class BuildService
      def initialize(name, definition, source_resolver_class: SourceResolver, compiler_factory: nil)
        @name = name
        @definition = definition
        @source_resolver_class = source_resolver_class
        @compiler_factory = compiler_factory
      end

      def compile_and_load
        compiler = native_extension_compiler
        sources = resolved_sources(:c)
        extension_name = compiler.extension_name_for(generate_c_code(sources))
        c_code = generate_c_code(sources, extension_name: extension_name)
        artifact = compiler.build(c_code, ext_name: extension_name)

        begin
          require artifact.file
        rescue LoadError
          artifact = compiler.build(c_code, ext_name: extension_name, again: true)
          require artifact.file
        end
        CompiledShader.new(@name, artifact.ext_name, @definition.uniforms)
      end

      def build_metal_shader
        translator = MSL::Translator.new(@definition.uniforms, *translation_sources(:msl), name: @name)
        msl_source = translator.translate

        MSL::Shader.new(@name, @definition.uniforms, msl_source)
      end

      def build_wgsl_shader
        validate_wgsl_module_names!
        WGSL::Translator.new(@definition.uniforms, *translation_sources(:wgsl), name: @name).translate
      end

      def build_glsl_shader(version: "450")
        glsl_translator(version: version).translate
      end

      def build_glsl_functions(textures: {})
        glsl_translator.translate_functions(textures: textures)
      end

      def transpile_fragment(target)
        return "" unless @definition.fragment_block

        source_resolver.fragment_code(target)
      end

      def transpile_helpers(target)
        return "" unless @definition.helpers_block

        source_resolver.helpers_code(target)
      end

      private

      def glsl_translator(**options)
        GLSL::Translator.new(@definition.uniforms, *translation_sources(:glsl), name: @name, **options)
      end

      def generate_c_code(sources, extension_name: @name)
        helpers_code, fragment_code = sources
        codegen = CodeGenerator.new(
          @name,
          @definition.uniforms,
          -> { helpers_code },
          -> { fragment_code },
          extension_name: extension_name
        )
        codegen.generate
      end

      def resolved_sources(target)
        source_resolver.sources_for(target)
      end

      def translation_sources(target)
        source_resolver.translation_sources_for(target)
      end

      def source_resolver
        @source_resolver ||= @source_resolver_class.new(@definition)
      end

      def native_extension_compiler
        @native_extension_compiler ||= if @compiler_factory
                                         @compiler_factory.call(@name)
                                       else
                                         NativeExtensionCompiler.new(@name)
                                       end
      end

      def validate_wgsl_module_names!
        resources = @definition.uniforms.filter_map do |name, type|
          [name, :"#{name}_sampler"] if type == :sampler2D
        end.flatten
        generated = %i[u output_texture rlsl_mod shader_fragment main] + WGSL::Translator::RUNTIME_FUNCTIONS.keys.map(&:to_sym)
        functions = @definition.custom_functions.keys
        conflicts = (resources & (generated + functions)) | (functions & generated)
        return if conflicts.empty?

        raise ArgumentError, "WGSL module name conflict: #{conflicts.join(', ')}"
      end
    end
  end
end
