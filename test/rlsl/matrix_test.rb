# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class MatrixTest < Test::Unit::TestCase
  include ShaderTargets

  test "one scalar fills the diagonal of a matrix" do
    assert_gpu_targets_compile(build_shader(<<~RUBY, helpers: "IDENTITY = mat3(1.0)"))
      a = mat2(u.time + 0.5) * mat2(2)
      b = mat4(0.5)
      vec3(a * vec2(0.5), 0.0) + IDENTITY * (b * vec4(1.0)).xyz
    RUBY
  end

  test "every matrix size has an inverse" do
    assert_gpu_targets_compile(build_shader(<<~RUBY))
      a = inverse(mat2(2.0, 0.0, 0.0, 4.0)) * vec2(1.0)
      b = inverse(mat3(2.0)) * vec3(1.0)
      c = inverse(mat4(2.0)) * vec4(1.0)
      vec3(a, 0.0) + b + c.xyz
    RUBY
  end

  test "only the inverse functions a shader calls are generated" do
    source = build_shader("vec3(inverse(mat2(2.0)) * vec2(1.0), 0.0)").build_wgsl_shader

    assert_include source, "fn rlsl_inverse_mat2("
    assert_not_include source, "fn rlsl_inverse_mat3("
  end

  test "constructor arguments that only GLSL accepts are rejected elsewhere" do
    builder = build_shader("mat3(mat4(1.0)) * vec3(1.0)")

    assert_include builder.build_glsl_shader, "mat3(mat4(1.0))"
    error = assert_raise(RLSL::Prism::TargetCapabilityError) { builder.build_wgsl_shader }
    assert_include error.message, "mat3(mat4) is not supported on WGSL; pass one scalar, 9 scalars, or 3 vec3 columns"
  end

  test "matrix functions reject other types" do
    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("inverse(vec3(1.0))").build_glsl_shader }

    assert_include error.message, "expected matrix, got vec3"
  end
end
