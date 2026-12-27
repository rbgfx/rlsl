# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class FbmTest < Test::Unit::TestCase
  include ShaderTargets

  test "fbm adds up layers of noise, each half as strong and twice as fine" do
    second = "vec2(1.6 * 3.25 - 1.2 * 2.5, -1.6 * 2.5 - 1.2 * 3.25) + 17.0"
    layers = "(noise(vec2(3.25, -2.5)) * 2.0 + noise(#{second})) / 3.0"
    assert_shader_color([0.5] * 3, "vec3(0.5 + fbm(vec2(3.25, -2.5), 2) - #{layers})")

    second = "vec3(1.6 * 0.5 + 1.2 * 0.75, 1.6 * 0.75 - 1.2 * 0.5, 2.5) + 17.0"
    layers = "(noise(vec3(0.5, 0.75, 1.25)) * 2.0 + noise(#{second})) / 3.0"
    assert_shader_color([0.5] * 3, "vec3(0.5 + fbm(vec3(0.5, 0.75, 1.25), 2) - #{layers})")
  end

  test "one layer is plain noise, and none is black" do
    assert_shader_color([0.5, 0.0, 0.5], "vec3(0.5 + fbm(vec2(3.25, -2.5), 1) - noise(vec2(3.25, -2.5)), fbm(vec2(3.25, -2.5), 0), 0.5)")
  end

  test "a helper named fbm replaces it, and wrong arguments are reported" do
    builder = build_shader("vec3(fbm(0.5))", helpers: "def fbm(x)\n  x * 0.5\nend") do
      define :fbm, returns: :float, params: { x: :float }
    end
    assert_rendered_color([0.25] * 3, builder)
    assert_not_include builder.build_glsl_shader, "rlsl_fbm"

    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("vec3(fbm(0.5, 5))").build_glsl_shader }
    assert_include error.message, "expected vec2 or vec3, got float"
    assert_raise(RLSL::Prism::SignatureError) { build_shader("vec3(fbm(frag_coord))").build_glsl_shader }
  end
end
