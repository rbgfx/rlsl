# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class UniformNameTest < Test::Unit::TestCase
  include ShaderTargets

  Image = Struct.new(:width, :height, :bytes)

  test "uniforms may have the names that the native renderer uses for its own arguments" do
    builder = RLSL::ShaderBuilder.new(:own_names)
    builder.uniforms do
      float :width
      float :height
      vec2 :buffer
      sampler2D :image
      float :image_bytes
    end
    builder.fragment_source("|p, r, u|\nvec3(u.width, u.height, u.buffer.y) * texture(u.image, p).r * u.image_bytes")
    pixel = "\0".b * 4
    image = Image.new(1, 1, "\xFF".b * 4)

    builder.compile_and_load.render(pixel, 1, 1, width: 0.2, height: 0.4, buffer: [0.0, 0.6], image: image, image_bytes: 1.0)

    assert_equal [51, 102, 153], pixel.bytes.first(3).reverse
    assert_gpu_targets_compile(builder)
  end
end
