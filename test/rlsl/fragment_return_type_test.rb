# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class FragmentReturnTypeTest < Test::Unit::TestCase
  include ShaderTargets

  test "a fragment that does not return vec3 names the type and the location" do
    {
      "color = vec4(1.0)\ncolor" => "Shader fragment returns :vec4, expected :vec3; add .rgb at (shader source):3:1",
      "0.5" => "Shader fragment returns :float, expected :vec3; write vec3(value) for a gray at (shader source):2:1",
      "return frag_coord if u.time > 0.0\nvec3(1.0)" => "returns :vec2, expected :vec3 at (shader source):2:8",
      "if u.time > 0.0\n  vec3(1.0)\nelse\n  1\nend" => "returns :int, expected :vec3; write vec3(value) for a gray at (shader source):5:3"
    }.each do |source, message|
      %i[build_glsl_shader build_wgsl_shader build_metal_shader compile_and_load].each do |build|
        error = assert_raise(RLSL::Prism::SignatureError) { build_shader(source).public_send(build) }
        assert_include error.message, message
      end
    end
  end

  test "early and assigned vec3 returns are accepted" do
    assert_shader_color([0.25, 0.5, 0.75], "return vec3(1.0) if u.time > 0.9\ncolor = vec3(0.25, 0.5, 0.75)")
  end
end
