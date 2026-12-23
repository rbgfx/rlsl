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

  test "helpers keep their source order when it is already valid" do
    transpiler = RLSL::Prism::Transpiler.new
    signatures = %i[b a].to_h { |name| [name, { returns: :float, params: {} }] }
    code = transpiler.transpile_helpers_source("def b\n  1.0\nend\ndef a\n  2.0\nend", :glsl, signatures)

    assert_operator code.index("float b()"), :<, code.index("float a()")
  end
end
