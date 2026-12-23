# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ComponentwiseBuiltinsTest < Test::Unit::TestCase
  include ShaderTargets

  test "one-argument math functions apply to each component" do
    assert_shader_color([0.25, 0.75, 0.5], <<~RUBY)
      a = fract(vec2(1.25, -0.25))
      b = abs(vec3(-0.5, 0.5, 0.0)) + sin(vec3(0.0)) + sqrt(vec3(0.0, 0.0, 0.25)) - floor(vec3(0.5))
      c = cos(vec4(0.0)) * sign(vec4(-1.0)) + ceil(vec4(0.5)) + exp(vec4(0.0)) - 1.0
      vec3(a.x, a.y, b.z) + c.xyz
    RUBY
  end

  test "functions of several vectors apply to each component" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = vec3(0.5, 0.5, 1.5)
      low = min(max(a, vec3(0.0, 0.25, 0.75)), vec3(1.0))
      p = pow(low, vec3(2.0, 1.0, 1.0))
      m = mod(vec3(2.25, -0.5, 3.75), vec3(1.0))
      mix(p, m, vec3(1.0, 0.0, 1.0)) + atan(vec3(0.0), vec3(1.0)) + step(vec3(2.0), a)
    RUBY
  end

  test "bounds and weights may be scalars next to a vector" do
    assert_shader_color([0.25, 0.5, 1.0], <<~RUBY)
      a = vec3(-1.0, 0.5, 3.0)
      b = clamp(a, 0.25, 1)
      c = max(min(a, 1.0), 0.25)
      d = mix(b, c, 0.5)
      e = step(0.5, a) * smoothstep(0.0, 1.0, a) * mod(a, 0.5)
      d + e
    RUBY
  end

  test "modulo applies to vectors and floors negative operands" do
    assert_shader_color([0.75, 0.5, 0.25], <<~RUBY)
      a = vec2(-0.25, 1.5) % 1.0
      b = 1.25 % vec2(1.0, 2.0)
      vec3(a.x, a.y, b.x)
    RUBY
  end

  test "integer arguments stay integers" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      values = [0.25, 0.5, 0.75]
      i = 0 - 7
      a = abs(i) % 7
      b = sign(i) + 2
      c = max(min(i, 4), 2)
      vec3(values[a], values[clamp(b, 0, 2)], values[c])
    RUBY
  end

  test "built-ins may be called as methods" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      x = 2.0
      v = vec2(-1.0, 0.5)
      vec3(x.clamp(0.0, 0.25), v.max(0.0).y, x.min(0.75))
    RUBY
  end

  test "argument combinations that GLSL lacks are rejected with the expected type" do
    {
      "max(1.0, vec3(0.0))" => "Invalid argument 1 for max: expected vec3, got float",
      "pow(vec3(1.0), 2.0)" => "Invalid argument 2 for pow: expected vec3, got float",
      "clamp(vec3(1.0), vec3(0.0), 1.0)" => "Invalid argument 3 for clamp: expected vec3, got float",
      "mix(vec3(1.0), vec2(0.0), 0.5)" => "Invalid argument 2 for mix: expected vec3, got vec2",
      "min(true, 1.0)" => "Invalid argument 1 for min: expected float, got bool"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader(source).build_glsl_shader }
      assert_include error.message, message
    end
  end
end
