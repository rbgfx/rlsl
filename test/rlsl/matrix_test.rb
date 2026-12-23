# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class MatrixTest < Test::Unit::TestCase
  include ShaderTargets

  test "one scalar fills the diagonal of a matrix" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY, helpers: "IDENTITY = mat3(1.0)")
      a = mat2(u.time + 0.5) * mat2(2)
      b = mat4(0.25)
      vec3(a * vec2(0.0, 0.125), 0.5) + IDENTITY * (b * vec4(1.0)).xyz
    RUBY
  end

  test "every matrix size has an inverse" do
    a = "mat2(1.0, 1.0, 0.0, 2.0)"
    b = "mat3(2.0, 0.5, 0.25, 0.1, 3.0, 0.2, 0.3, 0.4, 4.0)"
    c = "mat4(2.0, 0.5, 0.25, 0.1, 0.2, 3.0, 0.2, 0.3, 0.3, 0.4, 4.0, 0.1, 0.5, 0.2, 0.1, 1.5)"
    v = "vec4(0.25, 0.5, 0.75, 1.0)"

    assert_shader_color([0.25, 0.125, 0.0], "vec3(inverse(#{a}) * vec2(0.25, 0.5), 0.0)")
    assert_shader_color([0.25, 0.5, 0.75], "m = #{b}\ninverse(m) * (m * #{v}.xyz)")
    assert_shader_color([0.25, 0.5, 0.75], "m = #{c}\n(m * (inverse(m) * #{v})).xyz")
  end

  test "matrices multiply vectors and matrices by column" do
    assert_shader_color([0.25, 0.4375, 0.75], <<~RUBY)
      a = mat2(0.0, 1.0, 2.0, 3.0)
      b = mat2(vec2(1.0, 2.0), vec2(3.0, 4.0))
      column = a * b * vec2(0.0625, 0.0)
      row = vec2(0.125, 0.125) * a
      vec3(column.x, column.y, row.y) + vec3(0.0, 0.0, row.x)
    RUBY
  end

  test "matrices add, scale, transpose, and have a determinant" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = mat2(0.1, 0.2, 0.3, 0.4)
      b = -a / 2 + 3 * a - a
      c = transpose(b) * vec2(1.0, 0.0)
      d = mat3(2.0, 0.0, 1.0, 0.0, 3.0, 0.0, 1.0, 0.0, 2.0)
      vec3(c.x + 0.1, c.y + 0.05, determinant(d) / 12.0)
    RUBY
  end

  test "an index selects a column, and then a row" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      m = mat3(0.0, 0.0, 0.0, 0.25, 0.0, 0.0, 0.0, 0.5, 0.75)
      i = 2
      vec3(m[1].x, m[i][1], m[i][i])
    RUBY
  end

  test "helpers take and return matrices" do
    helpers = "def turn(a)\n  mat2(cos(a), sin(a), -sin(a), cos(a))\nend\ndef apply(m, p)\n  m * p\nend"
    assert_shader_color([0.25, 0.5, 0.0], "vec3(apply(turn(PI * 0.5), vec2(0.5, -0.25)), 0.0)", helpers: helpers) do
      define :turn, returns: :mat2, params: { a: :float }
      define :apply, returns: :vec2, params: { m: :mat2, p: :vec2 }
    end
  end

  test "operations that no target defines are rejected" do
    {
      "mat2(1.0) * mat3(1.0)" => "Cannot apply * to mat2 and mat3",
      "mat2(1.0) + vec2(1.0)" => "Cannot apply + to mat2 and vec2",
      "mat2(1.0) % 2.0" => "Cannot apply % to mat2 and float"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader(source).build_glsl_shader }
      assert_include error.message, message
    end
  end

  test "operations that only GLSL defines are rejected elsewhere" do
    builder = build_shader("(mat3(1.0) + 1.0) * vec3(1.0)")

    assert_include builder.build_glsl_shader, "mat3(1.0) + 1.0"
    error = assert_raise(RLSL::Prism::TargetCapabilityError) { builder.compile_and_load }
    assert_include error.message, "mat3 + float is not supported on C"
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
