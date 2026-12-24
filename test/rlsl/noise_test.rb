# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class NoiseTest < Test::Unit::TestCase
  include ShaderTargets

  test "noise gives known values between which it is smooth" do
    corners = [[3, -2], [4, -2]].map { |x, y| cell(x, y, 0) }

    assert_shader_color([*corners, corners.sum / 2], "vec3(noise(vec2(3.0, -2.0)), noise(vec2(4.0, -2.0)), noise(vec2(3.5, -2.0)))")
    assert_shader_color([cell(1, 2, 3), cell(1, 2, 0), cell(5, 0, 0)], "vec3(noise(vec3(1.0, 2.0, 3.0)), noise(vec3(1.0, 2.0, 0.0)), noise(5))")
  end

  test "helpers may use noise" do
    helpers = "def clouds(p)\n  noise(p) * 0.5\nend"

    assert_shader_color([cell(7, 9, 0) / 2] * 3, "vec3(clouds(vec2(7.0, 9.0)))", helpers: helpers) do
      define :clouds, returns: :float, params: { p: :vec2 }
    end
  end

  test "a helper named noise replaces the built-in function" do
    builder = build_shader("vec3(noise(0.5))", helpers: "def noise(x)\n  x * 0.5\nend") do
      define :noise, returns: :float, params: { x: :float }
    end

    assert_rendered_color([0.25] * 3, builder)
    assert_gpu_targets_compile(builder)
    assert_not_include builder.build_wgsl_shader, "rlsl_noise"
  end

  test "wrong arguments are reported, and a uniform named noise is suggested" do
    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("vec3(noise(vec4(1.0)))").build_glsl_shader }
    assert_include error.message, "expected float or vec2 or vec3, got vec4"

    builder = RLSL::ShaderBuilder.new(:named)
    builder.uniforms { sampler2D :noise }
    builder.fragment_source("|p, r, u|\ntexture(noise, p / r).rgb")
    error = assert_raise(RLSL::Prism::SignatureError) { builder.build_glsl_shader }
    assert_include error.message, "did you mean u.noise?"
  end

  private

  # The random value of a cell, calculated with Ruby's integers.
  def cell(x, y, z)
    n = int32(x * 374761393 + y * 668265263 + z * 1440662683)
    n = int32((n ^ ((n >> 15) & 0x1ffff)) * 739982445)
    n = int32((n ^ ((n >> 12) & 0xfffff)) * 695872825)
    ((n ^ ((n >> 15) & 0x1ffff)) & 0xffffff) / 16777215.0
  end

  def int32(value)
    (value + 2**31) % 2**32 - 2**31
  end
end
