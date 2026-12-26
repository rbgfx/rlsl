# frozen_string_literal: true

require_relative "code_generator/template_context"
require_relative "code_generator/math_prelude"
require_relative "code_generator/matrix_prelude"
require_relative "code_generator/texture_prelude"
require_relative "code_generator/uniform_struct_generator"
require_relative "code_generator/shader_function_generator"
require_relative "code_generator/ruby_wrapper_generator"

module RLSL
  class CodeGenerator
    def initialize(name, uniforms, helpers_block, fragment_block, extension_name: name)
      @context = TemplateContext.new(
        name: name,
        uniforms: uniforms,
        helpers_block: helpers_block,
        fragment_block: fragment_block,
        extension_name: extension_name
      )
    end

    def generate
      <<~C
        #include <ruby.h>
        #include <ruby/thread.h>
        #include <limits.h>
        #include <math.h>
        #include <stdint.h>
        #ifdef __APPLE__
        #include <dispatch/dispatch.h>
        #elif defined(__linux__)
        #include <pthread.h>
        #include <signal.h>
        #include <time.h>
        #include <unistd.h>
        #endif

        #{RLSL::C_TYPES}
        #{MathPrelude.code}
        #{MatrixPrelude.code_for(custom_helpers, @context.fragment_code)}
        #{TexturePrelude.code if @context.textures?}
        #{Library.code_for(:c, custom_helpers, @context.fragment_code)}
        #{UniformStructGenerator.new(@context).generate}
        #{custom_helpers}
        #{ShaderFunctionGenerator.new(@context).generate}
        #{RubyWrapperGenerator.new(@context).generate}

        #{init_function}
      C
    end

    private

    def custom_helpers
      @context.helpers_code
    end

    def init_function
      <<~C
        void Init_#{@context.extension_name}(void) {
          VALUE mRLSL = rb_define_module("RLSL");
          VALUE mShaders = rb_define_module_under(mRLSL, "CompiledShaders");
          rb_define_module_function(mShaders, "#{@context.extension_name}_render", shader_#{@context.name}_render, -1);
        }
      C
    end
  end
end
