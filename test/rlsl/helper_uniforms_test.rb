# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class HelperUniformsTest < Test::Unit::TestCase
  include ShaderTargets

  Image = Struct.new(:width, :height, :bytes)

  test "helpers read uniforms directly and through other helpers" do
    helpers = <<~RUBY
      def pulse(x)
        u.time * x
      end

      def twice
        pulse(1.0) + u.time
      end

      def untouched(x)
        u = x * 0.5
        u * u
      end
    RUBY
    assert_shader_color([0.25, 1.0, 0.25], "vec3(pulse(0.5), twice(), untouched(1.0))", helpers: helpers) do
      define :pulse, returns: :float, params: { x: :float }
      define :twice, returns: :float
      define :untouched, returns: :float, params: { x: :float }
    end
  end

  test "helpers read textures, vectors, and booleans" do
    builder = RLSL::ShaderBuilder.new(:helper_resources)
    builder.uniforms do
      sampler2D :albedo
      vec2 :offset
      bool :bright
    end
    builder.functions { define :tint, returns: :vec3, params: { uv: :vec2 } }
    builder.helpers_source(<<~RUBY)
      def tint(uv)
        albedo = texture(u.albedo, uv + u.offset).rgb
        u.bright ? albedo : albedo * 0.5
      end
    RUBY
    builder.fragment_source("|frag_coord, resolution, data|\ntint(vec2(0.0)) + texture(data.albedo, vec2(0.0)).rgb * 0.0")

    buffer = "\0".b * 4
    image = Image.new(2, 1, [200, 0, 0, 255, 0, 100, 40, 255].pack("C*"))
    builder.compile_and_load.render(buffer, 1, 1, albedo: image, offset: [1.0, 0.0], bright: false)

    assert_equal [20, 50, 0], buffer.bytes.first(3)
    assert_gpu_targets_compile(builder)
  end

  test "fragment coordinates and resolution must be passed to helpers" do
    error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) do
      build_shader("vec3(aspect())", helpers: "def aspect\n  resolution.x / resolution.y\nend") do
        define :aspect, returns: :float
      end.build_glsl_shader
    end

    assert_include error.message, "resolution is only available in the fragment"
  end
end
