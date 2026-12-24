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
      [3, "glow may have no value here; assign it before the condition or loop that sets it"],
    "vec3($gain)" =>
      [2, "Unknown global variable $gain (declare a uniform and read it as u.gain)"],
    "vec3($time)" =>
      [2, "Unknown global variable $time (declare a uniform and read it as u.time)"],
    "$gain = 1.0\n$gain += 0.5\nvec3($gain)" =>
      [3, "Unsupported syntax in a shader: global variable operator write; use a local variable"],
    "vec3([1.0, 0.0, 0.0])" =>
      [2, "Cannot pass array_float to vec3; use its elements, as in a[0]"],
    "a = [1.0, 2.0]\nb = a * 2.0\nvec3(b[0])" =>
      [3, "Cannot apply * to array_float and float; use its elements, as in a[0]"],
    "vec3([1.0, 0.5][0])" =>
      [2, "Assign the array to a variable before you read an element"],
    "vec3(u)" =>
      [2, "Cannot pass uniforms to vec3; read one of them, as in u.time"],
    "v = u\nvec3(v.time)" =>
      [2, "Cannot assign uniforms to v; read one of them, as in u.time"],
    "vec3(u[0])" =>
      [2, "Cannot index uniforms; read one of them, as in u.time"],
    "vec3(-u)" =>
      [2, "Cannot apply - to uniforms; read one of them, as in u.time"],
    "(u.time > 0.5) * vec3(1.0)" =>
      [2, "Cannot apply * to bool and vec3; write float(...) around the condition"],
    "p = vec3(1.0)\nvec3(p[3])" =>
      [3, "Index 3 is outside a vec3"],
    "x = (1.0; 2.0)\nvec3(x)" =>
      [2, "Parentheses need exactly one expression"]
  }.freeze

  test "Ruby that shaders cannot run names the line and what to write instead" do
    MISTAKES.each do |source, (line, message)|
      %i[build_glsl_shader build_wgsl_shader build_metal_shader compile_and_load].each do |build|
        error = assert_raise_kind_of(RLSL::Error, source) { build_shader(source).public_send(build) }
        assert_match(/\A#{Regexp.escape(message)} at \(shader source\):#{line}:\d+\z/, error.message)
      end
    end
  end

  test "vector functions name the types that a target does not accept" do
    {
      "vec3(dot(frag_coord, vec3(1.0)))" => [%i[c glsl wgsl msl], "Builtin dot requires two vectors of the same size on %s, got vec2 and vec3"],
      "vec3(normalize(u.time))" => [%i[c wgsl msl], "Builtin normalize requires vector arguments on %s, got float"],
      "vec3(length(u.time))" => [%i[c msl], "Builtin length requires vector arguments on %s, got float"],
      "vec3(mat3(1.0))" => [%i[c wgsl msl], "vec3(mat3) is not supported on %s; pass a column, as in m[0]"]
    }.each { |source, (targets, message)| assert_rejected_on(targets, message, source) }
  end

  test "GLSL and WGSL do not calculate with conditions" do
    {
      "vec3((u.time > 0.2) * 1.0)" => [%i[glsl wgsl], "Cannot apply * to bool and float; write float(...) around the condition"],
      "vec3((u.time > 0.2) == 1.0 ? 1.0 : 0.0)" => [%i[glsl wgsl], "Cannot apply == to bool and float; write float(...) around the condition"],
      "vec3(u.time > 0.2)" => [%i[wgsl], "vec3(bool) is not supported on WGSL; write float(...) around the condition"]
    }.each do |source, (targets, message)|
      assert_rejected_on(targets, message, source)
      assert_rendered_color([1.0, 1.0, 1.0], build_shader(source))
    end
    assert_shader_color([1.0, 1.0, 1.0], "vec3(float(u.time > 0.2) * float((u.time > 0.2) == true))")
  end

  test "helpers that call themselves are rejected where no compiler accepts them" do
    mutual = "def f(x)\n  g(x)\nend\n\ndef g(x)\n  f(x)\nend"
    recursive = "def f(x)\n  x > 1.0 ? f(x - 1.0) : g(x)\nend\n\ndef g(x)\n  x\nend"
    signatures = proc do
      define :f, returns: :float, params: { x: :float }
      define :g, returns: :float, params: { x: :float }
    end
    assert_rejected_on(%i[c glsl wgsl msl], /\AFunction [fg] calls itself; write a loop at \(shader source\):\d:1\z/, "vec3(f(2.5))", helpers: mutual, &signatures)
    assert_rejected_on(%i[glsl wgsl], "Function f calls itself; write a loop", "vec3(f(2.5))", line: 1, helpers: recursive, &signatures)
    assert_rendered_color([0.5, 0.5, 0.5], build_shader("vec3(f(2.5))", helpers: recursive, &signatures))
  end

  test "mistakes in helpers name the line" do
    {
      "def f(x)\n  x * $gain\nend" => "Unknown global variable $gain (declare a uniform and read it as u.gain) at (shader source):2:7",
      "def f(x)\n  x\nend\ndef f(x)\n  1.0\nend" => "Function f is defined twice at (shader source):4:1",
      "def f(x)\nend" => "function f does not return a value on every path; end it and each branch with a value at (shader source):1:1",
      "def f(x)\n  uv.x\nend" => "Unknown shader function uv (declare a uniform to use a Ruby variable from outside the shader) at (shader source):2:3"
    }.each do |helpers, message|
      error = assert_raise_kind_of(RLSL::Error, helpers) do
        build_shader("vec3(f(1.0))", helpers: helpers) { define :f, returns: :float, params: { x: :float } }.build_glsl_shader
      end
      assert_equal message, error.message
    end
  end

  test "several returned values are not one value" do
    pair = proc { define :pair, returns: %i[float float], params: { x: :float } }
    {
      "x = pair(1.0)\nvec3(x)" => "Cannot assign [:float, :float] to x; assign the values first, as in a, b = f(x)",
      "vec3(pair(1.0) + 1.0)" => "Cannot apply + to [:float, :float] and float; assign the values first, as in a, b = f(x)"
    }.each { |source, message| assert_rejected_on(%i[c glsl wgsl msl], message, source, helpers: "def pair(x)\n  [x, x]\nend", &pair) }
  end

  test "global variables of the shader, its helpers, and C helpers are known" do
    assert_shader_color([0.5, 0.5, 0.5], "$gain = 0.5\nvec3($gain)")
    assert_shader_color([0.25, 0.25, 0.25], "vec3($gain)", helpers: "$gain = 0.25")

    builder = build_shader("vec3($gain * u.time)")
    builder.helpers(:c) { "/* u and time */ static const float gain = 0.5f;" }
    assert_rendered_color([0.25, 0.25, 0.25], builder)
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

  private

  BUILDS = { c: :compile_and_load, glsl: :build_glsl_shader, wgsl: :build_wgsl_shader, msl: :build_metal_shader }.freeze

  def assert_rejected_on(targets, message, source, line: 2, helpers: nil, &functions)
    targets.each do |target|
      error = assert_raise_kind_of(RLSL::Error, source) { build_shader(source, helpers: helpers, &functions).public_send(BUILDS.fetch(target)) }
      if message.is_a?(Regexp)
        assert_match(message, error.message)
      else
        assert_match(/\A#{Regexp.escape(format(message, target.to_s.upcase))} at \(shader source\):#{line}:\d+\z/, error.message)
      end
    end
    (BUILDS.keys - targets).each do |target|
      assert_nothing_raised(source) { build_shader(source, helpers: helpers, &functions).public_send(BUILDS.fetch(target)) }
    end
  end
end
