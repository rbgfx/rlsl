# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class HsvTest < Test::Unit::TestCase
  include ShaderTargets

  test "hsv gives the colors of the rainbow on every target" do
    { 0 => [1, 0, 0], 1 => [1, 1, 0], 2 => [0, 1, 0], 3 => [0, 1, 1], 4 => [0, 0, 1], 5 => [1, 0, 1], 6 => [1, 0, 0], -1 => [1, 0, 1] }.each do |sixth, color|
      assert_shader_color(color.map(&:to_f), "hsv(#{sixth}.0 / 6.0, 1.0, 1.0)")
    end
    assert_shader_color([0.8, 0.6, 0.4], "hsv(1.0 / 12.0, 0.5, 0.8)")
    assert_shader_color([0.5, 0.5, 0.5], "hsv(3, 0, 0.5)")
  end

  test "hsv works next to noise, and a helper named hsv replaces it" do
    assert_gpu_targets_compile(build_shader("hsv(noise(0.5), noise(vec3(0.5)), 1.0)"))

    builder = build_shader("hsv(vec3(0.25))", helpers: "def hsv(c)\n  c * 2.0\nend") do
      define :hsv, returns: :vec3, params: { c: :vec3 }
    end
    assert_rendered_color([0.5] * 3, builder)
    assert_not_include builder.build_glsl_shader, "rlsl_hsv"
  end
end
