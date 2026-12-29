# frozen_string_literal: true

require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../test_helper"

class MSLShaderTest < Test::Unit::TestCase
  test "initializes with name, uniforms, and source" do
    uniforms = { time: :float, color: :vec3 }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "// MSL source")

    assert_equal :test, shader.name
    assert_equal "// MSL source", shader.msl_source
  end

  test "metal? returns true" do
    shader = RLSL::MSL::Shader.new(:test, {}, "")
    assert_true shader.metal?
  end

  test "render delegates to render_metal" do
    shader = RLSL::MSL::Shader.new(:test, {}, "")
    captured_args = nil

    shader.define_singleton_method(:render_metal) do |*args|
      captured_args = args
    end

    shader.render(:handle, 640, 480, { time: 1.0 })

    assert_equal [:handle, 640, 480, { time: 1.0 }], captured_args
  end

  test "metaco is loaded when it is needed" do
    Dir.mktmpdir("rlsl-metaco") do |directory|
      File.write(File.join(directory, "metaco.rb"), "module Metaco\n  NAME = 'stub'\nend\nputs 'loaded'\n")
      source = <<~RUBY
        require "rlsl"
        RLSL.to_msl(:plain) { fragment_source "vec3(0.0)" }
        puts "required"
        puts %s
      RUBY
      { "Metaco::NAME" => "stub", "RLSL::MSL::METACO_AVAILABLE" => "true" }.each do |expression, value|
        output, status = Open3.capture2e(RbConfig.ruby, "-I", directory, "-I", File.expand_path("../../lib", __dir__), "-e", format(source, expression))
        assert status.success?, output
        assert_equal ["required", "loaded", value], output.lines(chomp: true)
      end
    end
  end

  test "render gives Metal the uniforms and the textures in their order" do
    calls = draw_with_metaco(<<~RUBY)
      shader = RLSL::MSL::Shader.new(:drawn, { first: :sampler2D, time: :float, second: :sampler2D }, "source")
      2.times { |time| shader.render_metal(:window, 4, 3, { time: time }, textures: { first: :a, "second" => :b }, present: time == 1) }
    RUBY
    uniforms = ->(time) { [4, 3, time].pack("e3").ljust(256, "\0").unpack1("H*") }
    textures = [[:bind_compute_texture, :window, 0, :a], [:bind_compute_texture, :window, 1, :b]]

    assert_equal [
      [:compile_compute_shader, :window, "source"],
      *textures, [:dispatch_compute, :window, uniforms.call(0)],
      *textures, [:dispatch_compute, :window, uniforms.call(1)], [:present_compute, :window]
    ].map(&:inspect), calls
  end

  test "render says which texture or which gem is missing" do
    draw = <<~RUBY
      %s
      begin
        RLSL::MSL::Shader.new(:drawn, { first: :sampler2D }, "source").render_metal(:window, 4, 3, {}, textures: %s)
      rescue ArgumentError, LoadError => error
        Metaco::CALLS << [error.class.name, error.message]
      end
    RUBY
    {
      ["", "{}"] => ["ArgumentError", "missing texture uniform: first"],
      ["Metaco.singleton_class.undef_method(:bind_compute_texture)", "{ first: 1 }"] =>
        ["LoadError", "metaco texture support is required for sampler2D uniforms"],
      ["RLSL::MSL.send(:remove_const, :METACO_AVAILABLE)\nRLSL::MSL::METACO_AVAILABLE = false", "{ first: 1 }"] =>
        ["LoadError", "metaco gem is required for Metal rendering. Install it with: gem install metaco"]
    }.each { |values, error| assert_equal error.inspect, draw_with_metaco(format(draw, *values)).last }
  end

  test "prepare compiles again after a failure or another shader for the same window" do
    omit unless RLSL::MSL::METACO_AVAILABLE
    shader = RLSL::MSL::Shader.new(:test, {}, "test source")
    original = Metaco.method(:compile_compute_shader)
    attempts = 0
    calls = []
    Metaco.singleton_class.send(:remove_method, :compile_compute_shader)
    Metaco.define_singleton_method(:compile_compute_shader) do |handle, source|
      calls << [handle, source]
      attempts += 1
      raise RuntimeError, "compile failed" if attempts == 1
      true
    end
    assert_raise(RuntimeError) { shader.prepare(:handle) }
    assert_same shader, shader.prepare(:handle)
    assert_same shader, shader.prepare(:handle)
    assert_equal 2, attempts
    assert_equal [[:handle, "test source"]] * 2, calls

    other = RLSL::MSL::Shader.new(:other, {}, "other source")
    shader.prepare(:second_handle)
    other.prepare(:handle)
    [shader, shader].each { |current| current.prepare(:handle) }
    shader.prepare(:second_handle)
    assert_equal [[:second_handle, "test source"], [:handle, "other source"], [:handle, "test source"]], calls.drop(2)
  ensure
    if original
      Metaco.singleton_class.send(:remove_method, :compile_compute_shader)
      Metaco.define_singleton_method(:compile_compute_shader, original)
    end
  end

  # Runs a script with a stand-in for the metaco gem, and returns the calls that it got.
  def draw_with_metaco(script)
    Dir.mktmpdir("rlsl-metaco") do |directory|
      File.write(File.join(directory, "metaco.rb"), <<~RUBY)
        module Metaco
          CALLS = []
          %i[compile_compute_shader bind_compute_texture dispatch_compute present_compute].each do |name|
            define_singleton_method(name) do |*arguments|
              CALLS << [name, *arguments.map { |argument| argument.to_s.bytesize == 256 ? argument.unpack1("H*") : argument }]
            end
          end
        end
      RUBY
      output, status = Open3.capture2e(
        RbConfig.ruby, "-I", directory, "-I", File.expand_path("../../lib", __dir__), "-rrlsl", "-e",
        "RLSL::MSL::METACO_AVAILABLE\n#{script}\nputs Metaco::CALLS.map(&:inspect)"
      )
      assert status.success?, output
      output.lines(chomp: true)
    end
  end

  test "pack_uniforms packs float uniform" do
    uniforms = { time: :float }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { time: 1.5 }, 800, 600)

    assert_kind_of String, data
    assert_equal 256, data.length
  end

  test "pack_uniforms packs vec2 uniform" do
    uniforms = { pos: :vec2 }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { pos: [1.0, 2.0] }, 800, 600)

    assert_kind_of String, data
    assert_equal 256, data.length
  end

  test "pack_uniforms packs vec3 uniform" do
    uniforms = { color: :vec3 }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { color: [1.0, 0.5, 0.0] }, 800, 600)

    assert_kind_of String, data
    assert_equal 256, data.length
  end

  test "pack_uniforms packs vec4 uniform" do
    uniforms = { rgba: :vec4 }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { rgba: [1.0, 0.5, 0.0, 1.0] }, 800, 600)

    assert_kind_of String, data
    assert_equal 256, data.length
  end

  test "pack_uniforms packs int uniform" do
    uniforms = { frame: :int }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { frame: 7 }, 800, 600)

    unpacked = data[8, 4].unpack("l")
    assert_equal [7], unpacked
  end

  test "pack_uniforms packs bool uniform as int" do
    uniforms = { enabled: :bool }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, { enabled: true }, 800, 600)

    unpacked = data[8, 4].unpack("l")
    assert_equal [1], unpacked
  end

  test "pack_uniforms handles multiple uniforms" do
    uniforms = { time: :float, pos: :vec2, color: :vec3 }
    shader = RLSL::MSL::Shader.new(:test, uniforms, "")

    data = shader.send(:pack_uniforms, {
      time: 1.0,
      pos: [100.0, 200.0],
      color: [1.0, 0.0, 0.0]
    }, 800, 600)

    assert_kind_of String, data
    assert_equal 256, data.length
  end

  test "pack_uniforms includes resolution at start" do
    shader = RLSL::MSL::Shader.new(:test, {}, "")

    data = shader.send(:pack_uniforms, {}, 800, 600)

    unpacked = data[0, 8].unpack("ff")
    assert_in_delta 800.0, unpacked[0], 0.01
    assert_in_delta 600.0, unpacked[1], 0.01
  end

  test "pack_uniforms raises when a required uniform is missing" do
    shader = RLSL::MSL::Shader.new(:test, { time: :float }, "")

    error = assert_raise(ArgumentError) do
      shader.send(:pack_uniforms, {}, 800, 600)
    end

    assert_include error.message, "Missing uniform :time"
  end

  test "pack_uniforms raises for invalid vector values" do
    shader = RLSL::MSL::Shader.new(:test, { color: :vec3 }, "")

    error = assert_raise(RLSL::UniformValueError) do
      shader.send(:pack_uniforms, { color: [1.0, 0.5] }, 800, 600)
    end

    assert_include error.message, "expected vec3"
  end
end
