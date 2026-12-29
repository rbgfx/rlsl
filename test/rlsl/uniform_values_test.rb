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

  test "whole numbers and truth values are checked before a shader runs" do
    normalize = ->(type, value) { RLSL::UniformTypes.normalize_value(type, value, name: :flag, shader_name: :switch) }
    assert_equal [true, false, true, false], [true, false, 1, 0].map { |value| normalize.call(:bool, value) }
    assert_equal [-2**31, 2**31 - 1], [-2**31, 2**31 - 1].map { |value| normalize.call(:int, value) }
    { bool: [-1, 2, nil, "true"], int: [-2**31 - 1, 2**31, nil], float: ["wide", nil] }.each do |type, values|
      values.each do |value|
        error = assert_raise(RLSL::UniformValueError) { normalize.call(type, value) }
        assert_equal "Invalid value for uniform :flag in switch: expected #{type}, got #{value.inspect}", error.message
      end
    end
  end

  test "Metal takes up to 256 bytes of uniforms" do
    pack = lambda do |count|
      names = Array.new(count) { |index| :"value#{index}" }
      packer = RLSL::MSL::UniformBufferPacker.new(:full, names.to_h { |name| [name, :float] }, names)
      packer.pack(1, 2, names.each_with_index.to_h { |name, index| [name, index] })
    end
    full = pack.call(62)

    assert_equal [256, [1.0, 2.0, 0.0, 1.0], 61.0], [full.bytesize, full.unpack("e4"), full[-4..].unpack1("e")]
    error = assert_raise(ArgumentError) { pack.call(63) }
    assert_equal "Metal uniform buffer exceeds 256 bytes (260 bytes)", error.message
    error = assert_raise(ArgumentError) { RLSL::MSL::UniformBufferPacker.new(:named, { a: :float }, [:a]).pack(1, 1, {}) }
    assert_equal "Missing uniform :a in named", error.message
  end

  test "Metal aligns every uniform to its type" do
    types = { on: :bool, place: :vec2, off: :bool, tint: :vec3, count: :int, all: :vec4, last: :float }
    values = { on: true, place: [1, 2], off: false, tint: [3, 4, 5], count: -7, all: [6, 7, 8, 9], last: 10 }
    data = RLSL::MSL::UniformBufferPacker.new(:aligned, types, types.keys).pack(640, 480, values)

    assert_equal [640.0, 480.0, 1, 1.0, 2.0, 0], data.unpack("e2l<x4e2l<")
    assert_equal [3.0, 4.0, 5.0], data[32, 12].unpack("e3")
    assert_equal [-7], data[48, 4].unpack("l<")
    assert_equal [6.0, 7.0, 8.0, 9.0, 10.0], data[64, 20].unpack("e5")
  end

  test "WGSL uniforms have the offsets of the language" do
    layout = RLSL::WGSL::UniformLayout.build("resolution" => "vec2", time: :float, tint: :vec3, count: :int, place: :vec2, on: :bool, all: :vec4)

    assert_equal({ resolution: 0, time: 8, tint: 16, count: 28, place: 32, on: 40, all: 48 }, layout[:fields].transform_values { |field| field[:offset] })
    assert_equal({ offset: 0, type: :vec2 }, layout[:fields][:resolution])
    assert_equal [64, 0, 16, 16, 32], [layout[:size], *[{}, { a: :float }, { a: :vec4 }, { a: :vec4, b: :int }].map { |fields| RLSL::WGSL::UniformLayout.build(fields)[:size] }]
    error = assert_raise(ArgumentError) { RLSL::WGSL::UniformLayout.build(m: :mat4) }
    assert_equal "unsupported WGSL uniform type: mat4", error.message
  end

  test "every texture has its own binding" do
    builder = shader({ first: :sampler2D, time: :float, second: :sampler2D }, "vec3(textureSize(u.second), texture(u.first, frag_coord).x)")

    assert_equal %w[2 first 3 second], builder.build_glsl_shader.scan(/binding = (\d)\) uniform sampler2D (\w+)/).flatten
    wgsl = builder.build_wgsl_shader.scan(/@binding\((\d)\) var (\w+): (?:texture_2d<f32>|sampler);/)
    assert_equal [%w[2 first], %w[3 first_sampler], %w[4 second], %w[5 second_sampler]], wgsl
    assert_gpu_targets_compile(builder)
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
