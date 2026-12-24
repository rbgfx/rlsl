# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class HelperDefinitionsTest < Test::Unit::TestCase
  include ShaderTargets

  test "helper constants are declared on every target" do
    helpers = <<~RUBY
      SCALE = 0.5
      HALF_SCALE = SCALE * 0.5
      STEPS = [0.1, 0.4]
      BASE = vec3(-0.2, 0.3, 1)
    RUBY

    assert_shader_color([0.5, 0.25, 0.7], <<~RUBY, helpers: helpers)
      vec3(SCALE, HALF_SCALE, STEPS[1] + BASE.y)
    RUBY
  end

  test "a single-value vector constant fills every component" do
    helpers = "GRAY = vec3(0.5)\nPALETTE = [vec3(0.1), vec3(0.25)]"

    assert_shader_color([0.75, 0.75, 0.75], "GRAY + PALETTE[1]", helpers: helpers)
  end

  test "constants computed with vector operations and calls are declared on every target" do
    helpers = "LIGHT = normalize(vec3(3.0, 0.0, 4.0))\nDIM = LIGHT * 0.5"

    assert_shader_color([0.3, 0.0, 0.4], "DIM", helpers: helpers)
  end

  test "constants declared inside a fragment are valid on every target" do
    assert_shader_color([0.5, 0.25, 0.5], <<~RUBY)
      GAIN = 0.5
      OFFSET = u.time * GAIN
      vec3(GAIN, OFFSET, u.time)
    RUBY
  end

  test "helpers may use functions and constants defined below them" do
    helpers = <<~RUBY
      def outer(x)
        inner(x) + OFFSET
      end

      def inner(x)
        x * SCALE
      end

      OFFSET = 0.25
      SCALE = 0.5
    RUBY

    assert_shader_color([0.75, 0.5, 0.25], "vec3(outer(1.0), inner(1.0), OFFSET)", helpers: helpers) do
      define :outer, returns: :float, params: { x: :float }
      define :inner, returns: :float, params: { x: :float }
    end
  end

  test "helpers return several values, also of different types" do
    helpers = <<~RUBY
      def nearest(x)
        return x, vec2(0.75, x) if x > 0.5
        if x > 0.1
          [0, vec2(x, 1.0)]
        else
          [x, vec2(0.0)]
        end
      end
    RUBY

    signatures = proc { define :nearest, returns: %i[float vec2], params: { x: :float } }
    assert_shader_color([0.8, 0.75, 0.8], "distance, color = nearest(0.8)\nvec3(distance, color)", helpers: helpers, &signatures)
    assert_shader_color([0.0, 0.25, 1.0], "distance, color = nearest(0.25)\nvec3(distance, color)", helpers: helpers, &signatures)
  end

  test "values of different types may be assigned together but not stored in an array" do
    assert_shader_color([0.25, 1.0, 0.5], "a, b = 0.25, vec2(1.0, 0.5)\nvec3(a, b)")
    {
      "return 1.0, 0.5" => "Shader fragment returns [:float, :float], expected :vec3",
      "a = [1.0, vec2(1.0)]\nvec3(a[0])" => "Array elements have incompatible types: float, vec2",
      "a = u.time > 0.0 ? [1.0, vec2(1.0)] : [2.0, vec2(1.0)]\nvec3(0.0)" => "Cannot assign [:float, :vec2] to a",
      "a, b = [vec2(1.0), 1.0], 2.0\nvec3(b)" => "Cannot assign",
      "a, b = [1.0, 0.5], 2.0\nvec3(b)" => "Cannot assign array_float to a",
      "a = [[1.0, 2.0], 1.0]\nvec3(0.0)" => "Array elements have incompatible types: array_float, float"
    }.each do |fragment, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader(fragment).build_glsl_shader }
      assert_include error.message, message
    end
  end

  test "helpers keep their source order when it is already valid" do
    transpiler = RLSL::Prism::Transpiler.new
    signatures = %i[b a].to_h { |name| [name, { returns: :float, params: {} }] }
    code = transpiler.transpile_helpers_source("def b\n  1.0\nend\ndef a\n  2.0\nend", :glsl, signatures)

    assert_operator code.index("float b()"), :<, code.index("float a()")
  end
end
