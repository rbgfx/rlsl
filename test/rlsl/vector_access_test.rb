# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class VectorAccessTest < Test::Unit::TestCase
  include ShaderTargets

  test "texture coordinate names select components on every target" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      v = vec4(0.25, 0.5, 0.75, 1.0)
      vec3(v.s, v.st.y, v.stpq.p)
    RUBY
  end

  test "an index selects a component on every target" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      v = vec4(0.25, 0.5, 0.25, 1.0)
      points = [vec2(0.0), vec2(0.25, 0.5)]
      sum = 0.0
      3.times do |i|
        sum += v[i] if i > 0
      end
      vec3(v[0], points[1][1], sum)
    RUBY
  end

  test "only vectors, matrices, and arrays have integer indices" do
    {
      "x = 1.0\nvec3(x[0])" => "Cannot index float",
      "x = 1.0\nvec3(vec2(1.0)[x])" => "Index must be an integer, got float"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader(source).build_glsl_shader }
      assert_include error.message, message
    end
  end

  test "equality compares whole vectors" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = vec2(1.0, 2.0)
      r = a == vec2(1.0, 2.0) ? 0.25 : 0.0
      g = a != vec2(1.0, 3.0) ? 0.5 : 0.0
      b = !(vec3(1.0) == vec3(1.0, 1.0, 2.0)) && u.time > 0.0 ? 0.75 : 0.0
      vec3(r, g, b)
    RUBY
  end

  test "vectors have no order" do
    error = assert_raise(RLSL::Prism::SignatureError) do
      build_shader("vec3(1.0) < vec3(2.0) ? vec3(0.0) : vec3(1.0)").build_glsl_shader
    end

    assert_include error.message, "Cannot compare vec3 and vec3 with <"
  end
end
