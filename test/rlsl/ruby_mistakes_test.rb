# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class RubyMistakesTest < Test::Unit::TestCase
  include ShaderTargets

  MISTAKES = {
    "color = \"red\"\nvec3(1.0)" =>
      [2, "Unsupported syntax in a shader: string; shaders have no text; write a color as vec3(1.0, 0.0, 0.0)"],
    "x = 1.0\nputs x\nvec3(x)" =>
      [3, "Unknown shader function puts (return the value as a color to look at it, as in vec3(x))"],
    "vec3(rand)" =>
      [2, "Unknown shader function rand (compute noise from the position, as in fract(sin(dot(frag_coord, vec2(12.9898, 78.233))) * 43758.5453))"],
    "a = [1.0, 2.0].map { |x| x * 2.0 }\nvec3(a[0])" =>
      [2, "Blocks are only supported for Integer#times, each, Array#each_with_index, and loop; assign the elements of an array in a loop, as in a.length.times { |i| a[i] *= 2.0 }"],
    "a = [1.0, 2.0]\nvec3(a.sum)" =>
      [3, "Unknown field \"sum\" for array_float (add the elements in a loop, as in a.each { |x| total += x })"],
    "@gain = 1.0\nvec3(1.0)" =>
      [2, "Unsupported syntax in a shader: instance variable write; use a local variable"],
    "p = Vector[1.0, 2.0]\nvec3(1.0)" =>
      [2, "Unknown constant Vector (write vec2, vec3, or vec4, as in vec3(1.0, 0.0, 0.0))"],
    "Vec3.new(1.0, 2.0, 3.0)" =>
      [2, "Shaders have no objects; write vec2, vec3, or vec4, as in vec3(1.0, 0.0, 0.0)"],
    "vec3(GAIN)" =>
      [2, "Unknown constant GAIN (define it in the shader or its helpers, or declare a uniform)"],
    "vec3(M_PI)" =>
      [2, "Unknown constant M_PI (write PI)"],
    "vec3(Time.now)" =>
      [2, "Unknown constant Time (uniforms hold the time, as in u.time)"],
    "a = [1.0, 2.0]\nvec3(a[3 / 2])" =>
      [3, "Index must be an integer, got float; write int(...) around it, also after a division"],
    "(4 / 2).times { }\nvec3(1.0)" =>
      [2, "Loop bounds must be integers, got :int and :float; write int(...) around them, also after a division"],
    "total = 0\n5.times { total += 0.5 }\nvec3(total)" =>
      [3, "Cannot assign float to total (int); start it as a float, as in total = 0.0"],
    "vec3(1.0) if u.time > 1.0" =>
      [2, "shader fragment does not return a value on every path; end it and each branch with a vec3"],
    "[1.0, 0.0, 0.0]" =>
      [2, "Shader fragment returns [:float, :float, :float], expected :vec3; write vec3(red, green, blue)"],
    "x = nil\nvec3(1.0)" =>
      [2, "Unsupported syntax in a shader: nil; start with a number, as in 0.0"],
    "x, y = frag_coord\nvec3(x, y, 0.0)" =>
      [2, "Cannot split vec2 into 2 variables; assign its components, as in x, y = p.x, p.y"],
    "wave = ->(x) { sin(x) }\nvec3(wave.call(1.0))" =>
      [2, "Unsupported syntax in a shader: lambda; define a method in helpers"],
    "glow = 1.0 if u.time > 1.0\nvec3(glow)" =>
      [3, "glow may have no value here; assign it before the condition or loop that sets it"]
  }.freeze

  test "Ruby that shaders cannot run names the line and what to write instead" do
    MISTAKES.each do |source, (line, message)|
      %i[build_glsl_shader build_wgsl_shader build_metal_shader compile_and_load].each do |build|
        error = assert_raise_kind_of(RLSL::Error, source) { build_shader(source).public_send(build) }
        assert_match(/\A#{Regexp.escape(message)} at \(shader source\):#{line}:\d+\z/, error.message)
      end
    end
  end

  test "GLSL and WGSL reject numbers as conditions" do
    [
      "x = u.time ? 1.0 : 0.5\nvec3(x)",
      "x = 0.0\nx = 1.0 if u.time\nvec3(x)",
      "return vec3(1.0) unless u.time\nvec3(0.5)",
      "x = u.time > 0.0 && u.time\nvec3(1.0)"
    ].each do |source|
      %i[build_glsl_shader build_wgsl_shader].each do |build|
        error = assert_raise(RLSL::Prism::TargetCapabilityError) { build_shader(source).public_send(build) }
        assert_match(/\AA condition must be true or false, got float; compare it, as in x > 0\.0 at \(shader source\):\d:\d+\z/, error.message)
      end
      assert_nothing_raised { build_shader(source).build_metal_shader }
    end
    assert_rendered_color([1.0, 1.0, 1.0], build_shader("x = u.time ? 1.0 : 0.5\nvec3(x)"))
  end

  test "constants of C headers, C helpers, and Ruby helpers are known" do
    assert_rendered_color([0.5, 0.5, 0.5], build_shader("vec3(M_PI_4 / M_PI_2)"))
    assert_shader_color([0.25, 0.25, 0.25], "vec3(LEVEL)", helpers: "LEVEL = 0.25")

    builder = build_shader("vec3(LEVEL)")
    builder.helpers(:c) { "#define LEVEL 0.25f" }
    assert_rendered_color([0.25, 0.25, 0.25], builder)
  end

  test "variables that every branch assigns are known afterwards" do
    assert_shader_color([0.5, 0.25, 1.0], <<~RUBY)
      if u.time > 1.0
        a = 0.0
        b, c = 0.0, 0.0
      elsif u.time > 0.7
        a = 0.1
        b, c = 0.1, 0.1
      else
        a = 0.5
        b, c = 0.25, 1.0
      end
      vec3(a, b, c)
    RUBY
  end
end
