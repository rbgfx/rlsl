# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class RubySpellingTest < Test::Unit::TestCase
  include ShaderTargets

  test "functions of the Math module are the built-ins" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      vec3(Math.sqrt(0.0625), Math.cos(0) * u.time, Math.atan2(3.0, 4.0) - Math.atan2(3.0, 4.0) + 0.75)
    RUBY
  end

  test "Math functions without a built-in are rejected" do
    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("vec3(Math.hypot(3.0, 4.0))").build_glsl_shader }

    assert_equal "Unknown shader function hypot (write length(vec2(x, y))) at (shader source):2:6", error.message
  end

  test "min and max compare the elements of an array literal" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = [u.time, 0.25, 1].min
      b = [vec2(0.5, 0.1), vec2(0.2, 0.75)].max
      vec3([a].max, b.x, [0, b.y, a].max)
    RUBY
  end
end
