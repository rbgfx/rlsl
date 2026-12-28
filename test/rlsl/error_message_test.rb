# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ErrorMessageTest < Test::Unit::TestCase
  include ShaderTargets

  test "RLSL::Error catches wrong uniform values" do
    caught = begin
      raise RLSL::UniformValueError, "message"
    rescue RLSL::CompilationError
      flunk
    rescue RLSL::Error => error
      error
    end
    assert_kind_of ArgumentError, caught
    assert_false RLSL::Error === ArgumentError.new
  end

  test "errors in a block name the column in the file" do
    block = proc { |_p, _r, _u| vec3(oops(1.0), 0.0, 0.0) }
    column = File.readlines(__FILE__)[block.source_location[1] - 1].index("oops") + 1
    error = assert_raise(RLSL::Prism::SignatureError) { RLSL::Prism::Transpiler.new({}, {}).transpile(block, :c) }
    assert_include error.message, "#{File.basename(__FILE__)}:#{block.source_location[1]}:#{column}"

    block = proc do |_p, _r, _u|
      x = 1.0
      vec3(oops(x), 0.0, 0.0)
    end
    error = assert_raise(RLSL::Prism::SignatureError) { RLSL::Prism::Transpiler.new({}, {}).transpile(block, :c) }
    assert_include error.message, "#{File.basename(__FILE__)}:#{block.source_location[1] + 2}:12"
  end

  test "unknown names come with a hint and their location" do
    {
      "vec3(u.tme)" => 'Unknown uniform field "tme" (did you mean time?) at (shader source):2:6',
      "vec3(time)" => "Unknown shader function time (did you mean u.time?) at (shader source):2:6",
      "brightness = 0.5\nvec3(brigthness)" => "Unknown shader function brigthness (did you mean brightness?) at (shader source):3:6",
      "vec3(smothstep(0.0, 1.0, u.time))" => "Unknown shader function smothstep (did you mean smoothstep?) at (shader source):2:6",
      "vec3(frag_coord.lenght)" => 'Unknown field "lenght" for vec2 (did you mean length?) at (shader source):2:6',
      "vec3(factor)" => "Unknown shader function factor (declare a uniform to use a Ruby variable from outside the shader) at (shader source):2:6",
      "vec3(wiggle(1.0))" => "Unknown shader function wiggle at (shader source):2:6"
    }.each { |source, message| assert_shader_error(message, source) }
  end

  test "unknown names suggest declared helpers" do
    error = assert_raise(RLSL::Prism::SignatureError) do
      build_shader("vec3(ripples(1.0))", helpers: "def ripple(x)\n  sin(x)\nend") do
        define :ripple, returns: :float, params: { x: :float }
      end.build_glsl_shader
    end

    assert_equal "Unknown shader function ripples (did you mean ripple?) at (shader source):2:6", error.message
  end

  test "unsupported syntax is named as Ruby calls it" do
    {
      "vec3(@gain)" => "Unsupported syntax in a shader: instance variable read; declare a uniform to pass a value at (shader source):2:6",
      "color = { red: 1.0 }\nvec3(1.0)" => "Unsupported syntax in a shader: hash; use a variable for each value at (shader source):2:9"
    }.each { |source, message| assert_shader_error(message, source) }
  end

  test "vector constructors need as many components as the vector has" do
    {
      "vec3(u.time, 0.0)" => "vec3(float, float) has 2 components instead of 3 at (shader source):2:1",
      "vec3(frag_coord)" => "vec3(vec2) has 2 components instead of 3 at (shader source):2:1"
    }.each { |source, message| assert_shader_error(message, source) }

    error = assert_raise(RLSL::Prism::TargetCapabilityError) { build_shader("vec3(frag_coord, frag_coord)").build_wgsl_shader }
    assert_include error.message, "vec3(vec2, vec2) has 4 components instead of 3"
    assert_include build_shader("vec3(frag_coord, frag_coord)").build_glsl_shader, "vec3(frag_coord, frag_coord)"
  end

  test "a mistake in one row of a table is reported with its line" do
    rows = Array.new(50, "vec3(1.0, -2.0, 3.0)")
    {
      "vec3(1.0, 2.0)" => "vec3(float, float) has 2 components instead of 3 at (shader source):42:1",
      "vec3(wiggle(1.0))" => "Unknown shader function wiggle at (shader source):42:6"
    }.each do |row, message|
      assert_shader_error(message, "table = [\n#{[*rows.first(39), row, *rows].join(",\n")}\n]\ntable[0]")
    end
  end

  private

  def assert_shader_error(message, source)
    %i[build_glsl_shader build_wgsl_shader build_metal_shader compile_and_load].each do |build|
      error = assert_raise_kind_of(RLSL::Error) { build_shader(source).public_send(build) }
      assert_equal message, error.message
    end
  end
end
