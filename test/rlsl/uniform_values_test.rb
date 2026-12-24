# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class UniformValuesTest < Test::Unit::TestCase
  include ShaderTargets

  Image = Struct.new(:width, :height, :bytes)

  # Red, green / blue, white.
  QUAD = Image.new(2, 2, [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 0].pack("C*")).freeze

  test "matrix uniforms are given by column" do
    builder = shader({ a: :mat2, b: :mat3, c: :mat4 }, <<~RUBY)
      vec3((u.a * vec2(1.0, 0.0)).y, (u.b * vec3(0.0, 1.0, 0.0)).z, u.c[3][1])
    RUBY
    values = { a: [0, 0.25, 0, 0], b: [0, 0, 0, 0, 0, 0.5, 0, 0, 0], c: Array.new(16) { |index| index == 13 ? 0.75 : 0 } }

    assert_equal [63, 127, 191], render(builder, values)
    assert_gpu_targets_compile(builder)
  end

  test "Metal pads the columns of a mat3 uniform" do
    packer = RLSL::MSL::UniformBufferPacker.new(:test, { scale: :float, m: :mat3, end: :float }, %i[scale m end])

    floats = packer.pack(8, 4, scale: 0.5, m: (1..9).to_a, end: 10).unpack("e*")

    assert_equal [8, 4, 0.5, 0, 1, 2, 3, 0, 4, 5, 6, 0, 7, 8, 9, 0, 10], floats.first(17)
  end

  test "a matrix uniform with the wrong number of elements is rejected" do
    error = assert_raise(RLSL::UniformValueError) do
      RLSL::UniformTypes.normalize_value(:mat3, [1.0] * 4, name: :m)
    end
    assert_include error.message, "expected mat3"
  end

  test "textures start with their first row and blend neighboring texels" do
    builder = texture_shader("texture(u.image, vec2(u.x, u.y)).xyz")

    assert_equal [255, 0, 0], render(builder, image: QUAD, x: 0.25, y: 0.25)
    assert_equal [0, 255, 0], render(builder, image: QUAD, x: 0.75, y: 0.25)
    assert_equal [0, 0, 255], render(builder, image: QUAD, x: 0.25, y: 0.75)
    assert_equal [127, 127, 0], render(builder, image: QUAD, x: 0.5, y: 0.25)
    assert_equal [127, 127, 127], render(builder, image: QUAD, x: 0.5, y: 0.5)
  end

  test "texture coordinates are clamped to the edge" do
    builder = texture_shader("texture(u.image, vec2(u.x, u.y) / 0.0).xyz")

    assert_equal [255, 0, 0], render(builder, image: QUAD, x: -1.0, y: -1.0)
    assert_equal [255, 255, 255], render(builder, image: QUAD, x: 1.0, y: 1.0)
    assert_equal [255, 0, 0], render(builder, image: QUAD, x: 0.0, y: 0.0)
  end

  test "the right edge of a texture too wide for exact float coordinates stays inside the image" do
    width = 20_000_003
    image = Image.new(width, 1, ("\0\0\0\xFF".b * (width - 1)) << "\xFF\x00\x00\xFF".b)

    assert_equal [255, 0, 0], render(texture_shader("texture(u.image, vec2(u.x, u.y)).xyz"), image: image, x: 1.0, y: 0.5)
  end

  test "helpers take textures, and every texture function works" do
    builder = texture_shader("vec3(pick(u.image, 0.25).x, texture2D(u.image, vec2(0.75, 0.25)).y, textureLod(u.image, vec2(0.75, 0.75), 3.0).w)") do
      functions { define :pick, returns: :vec4, params: { map: :sampler2D, x: :float } }
      helpers_source("def pick(map, x)\n  texture(map, vec2(x, 0.25))\nend")
    end

    assert_equal [255, 255, 0], render(builder, image: QUAD, x: 0.0, y: 0.0)
    assert_gpu_targets_compile(builder)
  end

  test "textureSize gives the width and height of a texture" do
    builder = texture_shader("size = textureSize(u.image)\nvec3(size / 8.0, half_width(u.image))") do
      functions { define :half_width, returns: :float, params: { map: :sampler2D } }
      helpers_source("def half_width(map)\n  textureSize(map).x / 16.0 + textureSize(u.image).y * 0.0\nend")
    end

    assert_equal [127, 63, 63], render(builder, image: Image.new(4, 2, "\xFF".b * 32), x: 0.0, y: 0.0)
    assert_gpu_targets_compile(builder)
  end

  test "images whose size does not match their bytes are rejected" do
    builder = texture_shader("texture(u.image, vec2(u.x, u.y)).xyz")

    [Image.new(2, 3, QUAD.bytes), Image.new(0, 0, ""), Image.new(2, 2, nil), "image", nil].each do |image|
      error = assert_raise(RLSL::UniformValueError) { render(builder, image: image, x: 0.0, y: 0.0) }
      assert_include error.message, "uniform :image"
      assert_include error.message, "got #{image.class}"
    end
  end

  private

  def shader(uniforms, fragment, &block)
    builder = RLSL::ShaderBuilder.new(:uniform_values)
    builder.uniforms { uniforms.each { |name, type| public_send(type, name) } }
    builder.instance_eval(&block) if block
    builder.fragment_source("|frag_coord, resolution, u|\n#{fragment}")
    builder
  end

  def texture_shader(fragment, &block)
    shader({ x: :float, image: :sampler2D, y: :float }, fragment, &block)
  end

  def render(builder, values)
    buffer = "\0".b * 4
    builder.compile_and_load.render(buffer, 1, 1, values)
    buffer.bytes.first(3).reverse
  end
end
