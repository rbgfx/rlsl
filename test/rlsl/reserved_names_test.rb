# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ReservedNamesTest < Test::Unit::TestCase
  include ShaderTargets

  test "variables may use names that a target reserves" do
    assert_shader_color([0.25, 0.5, 1.0], <<~RUBY)
      half = 0.5
      double = half * 2.0
      sample = 0.25
      target = vec3(sample, half, double)
      output, input = [target.x, target.y]
      3.times { |filter| input += filter * 0.0 }
      vec3(output, input, target.z)
    RUBY
  end

  test "a variable may share its name with the function that computes it" do
    helpers = "def glow(x)\n  x * 0.5\nend"

    assert_shader_color([0.5, 0.25, 0.5], <<~RUBY, helpers: helpers) { define :glow, returns: :float, params: { x: :float } }
      length = length(vec2(0.3, 0.4))
      glow = glow(0.5)
      vec3(length, glow, length(vec2(0.0, 0.5)) * glow(2.0))
    RUBY
  end

  test "helpers may use names that a standard library defines" do
    helpers = <<~RUBY
      def random(p)
        p.x * 0.5
      end

      def index(x)
        random(vec2(x, 0.0)) * 0.5
      end

      def round(x)
        floor(x + 0.5) * 0.25
      end
    RUBY

    assert_shader_color([0.5, 0.25, 0.25], "vec3(random(vec2(1.0)), index(1.0), round(0.75))", helpers: helpers) do
      define :random, returns: :float, params: { p: :vec2 }
      define :index, returns: :float, params: { x: :float }
      define :round, returns: :float, params: { x: :float }
    end
  end

  test "a helper replaces the built-in function with the same name" do
    helpers = "def smoothstep(a, b, x)\n  (a + b + x) * 0.25\nend"

    assert_shader_color([0.75, 0.75, 0.75], "vec3(smoothstep(1.0, 1.0, 1.0))", helpers: helpers) do
      define :smoothstep, returns: :float, params: { a: :float, b: :float, x: :float }
    end
  end

  test "uniforms may use names that a target reserves" do
    builder = RLSL::ShaderBuilder.new(:reserved_uniforms)
    builder.uniforms do
      float :double
      vec2 :input
      sampler2D :sample
    end
    builder.fragment_source("|coord, size, u|\nvec3(u.double, u.input.x, texture(u.sample, coord / size).x)")
    assert_gpu_targets_compile(builder)

    native = RLSL::ShaderBuilder.new(:reserved_uniforms)
    native.uniforms { float :double }
    native.fragment_source("|coord, size, u|\nvec3(u.double)")
    buffer = "\0".b * 4
    native.compile_and_load.render(buffer, 1, 1, double: 1.0)
    assert_equal [255, 255, 255, 255], buffer.bytes
  end

  test "helper names must be identifiers" do
    error = assert_raise(ArgumentError) { RLSL::FunctionContext.new.define(:inside?, returns: :bool) }

    assert_include error.message, "function name"
  end
end
