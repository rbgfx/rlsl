# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ConditionalExpressionTest < Test::Unit::TestCase
  include ShaderTargets

  test "conditional expressions choose the same branch on every target" do
    assert_shader_color([1.0, 0.25, 0.5], <<~RUBY)
      a = u.time > 0.2 ? 1 : 0.5
      b = if u.time > 0.7 then 1.0 elsif u.time > 0.2 then 0.25 else 0.0 end
      c = u.time > 0.7 ? vec2(1.0, 0.0) : vec2(0.0, 0.5)
      vec3(a, b, c.y)
    RUBY
  end

  test "WGSL lowers a conditional expression to select" do
    wgsl = build_shader("x = u.time > 0.5 ? 1.0 : 0.25\nvec3(x)").build_wgsl_shader

    assert_include wgsl, "select(0.25, 1.0, u.time > 0.5)"
  end

  test "logical operators and comparisons mix on every target" do
    source = <<~RUBY
      a = u.time > 0.7 && u.time < 0.9 || u.time > 0.2 ? 1.0 : 0.0
      b = (u.time > 0.2) == (u.time < 0.7) ? 0.5 : 0.0
      c = (u.time > 0.7 || u.time > 0.2) && u.time < 0.4 ? 1.0 : 0.25
      vec3(a, b, c)
    RUBY
    assert_shader_color([1.0, 0.5, 0.25], source)
    wgsl = build_shader(source).build_wgsl_shader

    # WGSL rejects these without parentheses.
    assert_include wgsl, "(u.time > 0.7 && u.time < 0.9) || u.time > 0.2"
    assert_include wgsl, "(u.time > 0.2) == (u.time < 0.7)"
  end

  test "parenthesized conditional expressions can be operands" do
    assert_shader_color([0.5, 0.25, 0.75], <<~RUBY)
      a = (u.time > 0.2 ? 1.0 : 0.0) * 0.5
      b = 1.0 - (u.time > 0.7 ? 1.0 : (u.time > 0.2 ? 0.75 : 0.0))
      c = -(u.time > 0.2 ? 0.25 : 1.0) + 1.0
      vec3(a, b, c)
    RUBY
  end

  test "a conditional expression may call helpers and choose matrices" do
    helpers = <<~RUBY
      def half(x)
        x * 0.5
      end

      def level(x)
        x > 0.4 ? half(x) : (x > 0.2 ? half(half(x)) : 0)
      end

      def color(x)
        u = level(x)
        u > 0.0 ? vec3(u, level(1.0), 0.0) : vec3(half(1.0))
      end
    RUBY
    fragment = <<~RUBY
      turn = u.time > 0.7 ? mat2(1.0) : mat2(0.0, 1.0, 1.0, 0.0)
      p = vec3(0.0)
      p.xy = u.time > 0.2 ? turn * vec2(0.0, half(0.5)) : vec2(half(1.0))
      p.x = (u.time > 0.7 ? 1.0 : half(1.5))
      return u.time > 0.2 ? color(0.5) + vec3(0.0, 0.0, p.x) : vec3(half(1.0)) if u.time > 0.1
      vec3(0.0)
    RUBY
    assert_shader_color([0.25, 0.5, 0.75], fragment, helpers: helpers) do
      define :half, returns: :float, params: { x: :float }
      define :level, returns: :float, params: { x: :float }
      define :color, returns: :vec3, params: { x: :float }
    end
  end

  test "an assignment inside a conditional expression is rejected" do
    error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) do
      build_shader("z = if u.time > 0.5 then y = 1.0 else 0.0 end\nvec3(z)").build_glsl_shader
    end

    assert_include error.message, "branches must be single expressions"
  end
end
