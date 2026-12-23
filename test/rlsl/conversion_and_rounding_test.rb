# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ConversionAndRoundingTest < Test::Unit::TestCase
  include ShaderTargets

  test "numbers convert between integers and floats" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      x = u.time * -5.5
      i = int(x) + 3
      j = (x * -1.0).to_i % 3
      vec3(float(i) + 0.25 - 1.0.to_i, j.to_f / 4.0, float(x < 0.0) * 0.75)
    RUBY
  end

  test "only scalars convert" do
    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("vec3(int(vec2(1.0)))").build_glsl_shader }

    assert_include error.message, "Invalid argument 1 for int: expected scalar, got vec2"
  end

  test "round takes the even neighbor of a half, and trunc drops the fraction" do
    assert_shader_color([0.5, 0.25, 0.75], <<~RUBY)
      a = round(vec3(0.5, 1.5, -2.5))
      b = trunc(vec3(1.75, -1.75, 0.5))
      vec3(a.x + a.y, b.x + b.y + 1.0, a.z * -1.5) * 0.25 + vec3(0.0, 0.0, b.z)
    RUBY
  end

  test "exponential, hyperbolic, and angle functions accept floats and vectors" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = exp2(vec2(-2.0, -1.0)) + log2(vec2(1.0))
      b = cosh(vec3(0.0)) + sinh(vec3(0.0)) + tanh(vec3(20.0)) - 2.0
      c = inversesqrt(vec4(16.0)).w * 3.0
      d = degrees(radians(vec2(90.0))).x / 90.0 - sin(radians(90))
      vec3(a.x, a.y, c) + b + d
    RUBY
  end

  test "saturate limits a value to the range from 0 to 1" do
    assert_shader_color([0.0, 0.5, 1.0], "saturate(vec3(-1.0, 0.5, 2.0)) * saturate(2)")
  end

  test "built-ins without arguments may be called as methods" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      x = -1.25
      vec3(x.abs.fract, vec2(0.3, 0.4).length, (x.floor + 2.75).abs)
    RUBY
  end

  test "reflect and refract accept every vector size" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = reflect(vec2(0.25, -0.5), vec2(0.0, 1.0))
      b = refract(vec4(0.0, 0.0, 0.0, -1.0), vec4(0.0, 0.0, 0.0, 1.0), 0.5)
      vec3(a.x, a.y, -0.75 * b.w)
    RUBY
  end

  test "a constructor drops the extra components of one longer vector" do
    assert_shader_color([0.25, 0.5, 0.75], "v = vec4(0.25, 0.5, 0.75, 1.0)\nvec3(vec2(v * 1.0), 0.0) + vec3(0.0, 0.0, vec3(v).z)")
  end
end
