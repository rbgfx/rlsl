# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class TextureNameTest < Test::Unit::TestCase
  include ShaderTargets

  Image = Struct.new(:width, :height, :bytes)

  FRAGMENTS = {
    "photo = texture(u.photo, vec2(0.5)).rgb\nphoto" => 0.5,
    "photo = texture(u.photo, vec2(0.5)).x\nphoto += texture(u.photo, vec2(0.5)).x * 0.5\nvec3(photo)" => 0.75,
    "photo = 0.25\nvec3(photo)" => 0.25,
    "c = 0.0\n2.times { |photo| c += texture(u.photo, vec2(0.5)).x * photo }\nvec3(c)" => 0.5,
    "photo_sampler = 0.5\ntexture(u.photo, vec2(0.5)).rgb * photo_sampler" => 0.25,
    "if u.time > 0.1\n  photo = texture(u.photo, vec2(0.5)).rgb\nelse\n  photo = vec3(0.0)\nend\nphoto" => 0.5,
    "photo, gain = texture(u.photo, vec2(0.5)).x, 0.5\nvec3(photo * gain + texture(u.photo, vec2(0.5)).x)" => 0.75,
    "blur(0.5)" => 0.5
  }.freeze

  test "variables and parameters may have the name of a texture" do
    FRAGMENTS.each do |fragment, value|
      builder = build_shader(fragment, helpers: "def blur(photo)\n  texture(u.photo, vec2(photo)).rgb\nend") do
        define :blur, returns: :vec3, params: { photo: :float }
      end
      builder.uniforms do
        float :time
        sampler2D :photo
      end

      buffer = "\0".b * 4
      builder.compile_and_load.render(buffer, 1, 1, time: 0.5, photo: Image.new(1, 1, [128, 128, 128, 255].pack("C4")))
      buffer.bytes.first(3).each { |channel| assert_in_delta value * 255, channel, 1.01, fragment }
      assert_gpu_targets_compile(builder)
    end
  end

  test "variables keep their name where they hide no texture" do
    builder = build_shader("photo = texture(u.photo, vec2(0.5)).rgb\nphoto")
    builder.uniforms { sampler2D :photo }

    assert_include builder.build_glsl_shader, "vec3 photo = textureLod(photo, "
    assert_include builder.build_wgsl_shader, "let photo: vec3<f32> = textureSampleLevel(photo, "
  end
end
