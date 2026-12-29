# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ConstantsTest < Test::Unit::TestCase
  include ShaderTargets

  HALF = proc { define :half, returns: :float, params: { x: :float } }

  test "constants and global variables of the shader can be calculated on every target" do
    {
      "K = u.time * 0.5\nvec3(K)" => [0.25, 0.25, 0.25],
      "K = [u.time, 1.0]\nvec3(K[0], K[1], 0.0)" => [0.5, 1.0, 0.0],
      "K = [vec2(u.time, 0.0), vec2(0.25) * 2.0]\nvec3(K[0].x, K[1].x, 0.0)" => [0.5, 0.5, 0.0],
      "$k = u.time * 0.5\nvec3($k)" => [0.25, 0.25, 0.25],
      "$k = [u.time, 1]\nvec3($k[0], $k[1], 0.0)" => [0.5, 1.0, 0.0],
      "sum = 0.0\n3.times do |i|\n  K = [u.time, 0.1]\n  sum += K[1]\nend\nvec3(sum)" => [0.3, 0.3, 0.3],
      "if u.time > 0.1\n  K = 0.5\n  return vec3(K)\nelse\n  K = 0.25\n  return vec3(K)\nend" => [0.5, 0.5, 0.5],
      "K = [0.25, 0.5].freeze\nvec3(K[0], K[1], [0.5, 0.75].max)" => [0.25, 0.5, 0.75]
    }.each { |fragment, color| assert_shader_color(color, fragment) }
  end

  test "constants of the helpers can come from others" do
    assert_shader_color([0.75, 0.25, 0.25], "K[1] + vec3(K[0].x, 0.0, 0.0)", helpers: "S = vec3(0.25)\nK = [S * 2.0, S]")
    assert_shader_color([0.25, 0.25, 0.25], "$k", helpers: "$k = vec3(0.5) * 0.5")
    assert_shader_color([0.5, 0.5, 0.5], "$k = 0.5\nvec3($k)", helpers: "$k = 0.25")

    helpers = "def half(x)\n  x * 0.5\nend\nK = half(1.0)"
    assert_rendered_color([0.5, 0.5, 0.5], build_shader("vec3(K)", helpers: helpers, &HALF))
    { build_glsl_shader: "GLSL", build_wgsl_shader: "WGSL" }.each do |build, target|
      assert_refused(4, "K of the helpers cannot come from a helper on #{target}; calculate it in the shader or in a method") do
        build_shader("vec3(K)", helpers: helpers, &HALF).public_send(build)
      end
    end
  end

  test "constants of the helpers cannot come from what changes" do
    { "K = u.time * 2.0" => ["K", "a uniform"], "K = [1.0, u.time]" => ["K", "a uniform"], "$k = u.time" => ["$k", "a uniform"], "K = frag_coord.x" => %w[K frag_coord],
      "K = resolution" => %w[K resolution] }.each do |line, (name, source)|
      %i[c msl wgsl glsl].each do |target|
        assert_refused(2, "#{name} of the helpers cannot come from #{source}; calculate it in the shader or in a method") do
          RLSL::Prism::Transpiler.new({ time: :float }, {}).transpile_helpers_source("A = 1.0\n#{line}", target)
        end
      end
    end
  end

  test "a name gets one value" do
    { "$k = 0.5\n$k = 1.0\nvec3($k)" => [3, "$k"], "$k = 0.5\nif u.time > 1.0\n  $k = 1.0\nend\nvec3($k)" => [4, "$k"], "K = 0.5\nK = 1.0\nvec3(K)" => [3, "K"] }.each do |fragment, (line, name)|
      assert_refused(line, "Cannot assign #{name} again; use a local variable") { transpile(fragment) }
    end
  end

  test "only pi and tau come from Math" do
    assert_equal "return vec3(3.14159265358979323846);\n", transpile("vec3(Math::PI)")
    { "Math::E" => "Math_E", "Circle::PI" => "Circle_PI", "Math::Circle::PI" => "Math_Circle_PI" }.each do |source, name|
      assert_refused(2, "Unknown constant #{name} (define it in the shader or its helpers, or declare a uniform)") { transpile("vec3(#{source})") }
    end
  end

  test "values that are returned early have the type of the shader" do
    ["return vec2(1.0)\nelse\n  return vec3(1.0)", "return vec3(1.0)\nelse\n  return vec2(1.0)", "return vec3(1.0)\nelsif u.time > 2.0\n  return vec2(1.0)\nelse\n  return vec3(1.0)"].each do |branches|
      error = assert_raise_kind_of(RLSL::Error) { transpile("if u.time > 1.0\n  #{branches}\nend") }
      assert_match(/vec2/, error.message)
    end
  end

  test "a method has the parameters of its signature" do
    error = assert_raise_kind_of(RLSL::Error) { build_shader("vec3(half(1.0))", helpers: "\ndef half(y)\n  y\nend", &HALF).build_glsl_shader }
    assert_match(/Function half parameters \[:y\] do not match signature \[:x\].*:2:1\z/, error.message)
  end

  test "variables of a loop end with it" do
    assert_shader_color([0.5, 0.5, 0.5], "i = 0\nwhile i < 3\n  k = vec2(1.0)\n  i += 1\nend\nk = 0.5\nvec3(k)")
    assert_refused(3, "Unknown shader function foo (did you mean floor?)") { transpile("i = 0\nwhile foo(i)\n  i += 1\nend\nvec3(1.0)") }
    assert_refused(3, "Blocks are only supported for Integer#times, each, Array#each_with_index, and loop") { transpile("a = 1.0\na.loop { break }\nvec3(a)") }
  end

  test "matrices are not compared outside of GLSL" do
    source = "m = mat2(1.0)\nm == m ? vec3(1.0) : vec3(0.0)"
    assert_include transpile(source), "m == m"
    %i[c msl wgsl].each { |target| assert_refused(3, "mat2 == mat2 is not supported on #{target.to_s.upcase}") { transpile(source, target) } }
  end

  test "a mistake in the syntax has its place" do
    body = "x = 1.0\ny = x +* 2.0\nvec3(y)"
    place = ::Prism.parse(body).errors.first.location
    error = assert_raise(RLSL::ParseError) { transpile("\n#{body}") }
    assert_match(/\AUnable to parse source unit body: .* at \(shader source\):#{place.start_line + 2}:#{place.start_column + 1}\z/m, error.message)
    assert_raise_message("Unable to parse source unit params") { RLSL::Prism::Transpiler.new({}, {}).transpile_source("|a, 1|\nvec3(1.0)", :glsl) }
  end

  test "several assignments can change the counter of a loop and a parameter" do
    assert_shader_color([0.75, 0.375, 0.0], <<~RUBY)
      sum = 0.0
      last = 0
      3.times do |i|
        i, part = i + 1, 0.25
        sum += part
        last = i
      end
      vec3(sum, last * 0.125, 0.0)
    RUBY
    assert_shader_color([0.75, 0.75, 0.75], "vec3(turn(0.25, 0.5))", helpers: "def turn(x, y)\n  x, y = y, x\n  x + y * 1.0\nend") do
      define :turn, returns: :float, params: { x: :float, y: :float }
    end
  end

  test "vectors to the power of vectors, and matrices times whole numbers" do
    assert_shader_color([0.25, 0.5, 1.0], "vec3(0.5) ** vec3(2.0, 1.0, 0.0)")
    assert_refused(2, "Vector size mismatch for **: vec3 and vec2") { transpile("vec3(0.5) ** vec2(2.0)") }
    assert_shader_color([0.5, 0.5, 0.5], "m = mat2(0.25) * 2\nn = 2 * mat2(0.25)\nvec3((m * vec2(1.0)).x, (n * vec2(1.0)).y, 0.5)")
  end

  test "only the counter that a method gives is known" do
    assert_refused(4, "i may have no value here; assign it before the condition or loop that sets it") do
      transpile("a = [0.25, 0.5]\nsum = 0.0\na.each { |v, i| sum += v * i }\nvec3(sum)")
    end
    assert_refused(2, "Unknown constant Array (define it in the shader or its helpers, or declare a uniform)") { transpile("a = Array.filled(4, 0.5)\nvec3(a[0])") }
    assert_refused(3, "Wrong number of arguments for min: expected 2, got 1") { transpile("x = u.time\nvec3(x.min)") }
  end

  test "MSL tells constants of the shader from its variables" do
    assert_equal "const float K = 0.5;\nfloat k = 0.25;\nreturn float3(K + k);\n", transpile("K = 0.5\n$k = 0.25\nvec3(K + $k)", :msl)
  end

  test "only GLSL compares whole arrays" do
    source = "a = [1.0, 2.0]\nb = [1.0, 3.0]\na == b ? vec3(1.0) : vec3(0.0)"
    assert_include transpile(source), "if (a == b)"
    %i[c msl wgsl].each { |target| assert_refused(4, "Cannot compare whole arrays on #{target.to_s.upcase}; compare their elements") { transpile(source, target) } }
    assert_refused(4, "Cannot apply == to array_float and float; use its elements, as in a[0]") { transpile("a = [1.0, 2.0]\nb = 1.0\na == b ? vec3(1.0) : vec3(0.0)") }
  end

  test "a method that returns several values returns as many as it says" do
    pair = ->(body) { RLSL::Prism::Transpiler.new({}, {}).transpile_helpers_source("def pair(x)\n  #{body}\nend", :glsl, { pair: { returns: %i[float float], params: { x: :float } } }) }
    { "x" => ":float", "[x, x, x]" => "[:float, :float, :float]", "[x, vec2(x)]" => "[:float, :vec2]" }.each do |body, type|
      assert_refused(2, "Function pair returns #{type}, expected [:float, :float]") { pair.call(body) }
    end
    assert_include pair.call("[x, 1]"), "return pair_result(x, float(1));"
  end

  test "methods cannot have the names that a WGSL module needs" do
    %i[main shader_fragment rlsl_mod output_texture u color_sampler].each do |name|
      builder = RLSL::ShaderBuilder.new(:names)
      builder.uniforms { sampler2D :color }
      builder.functions { define name, returns: :float, params: { x: :float } }
      builder.helpers_source("def #{name}(x)\n  x\nend")
      builder.fragment_source("vec3(#{name}(1.0))")
      assert_equal "WGSL module name conflict: #{name}", assert_raise(ArgumentError) { builder.build_wgsl_shader }.message
    end
  end

  private

  def transpile(fragment, target = :glsl)
    RLSL::Prism::Transpiler.new({ time: :float }, {}, fragment_type: :vec3).transpile_source("|frag_coord, resolution, u|\n#{fragment}", target)
  end

  def assert_refused(line, message, &block)
    error = assert_raise_kind_of(RLSL::Error, &block)
    assert_equal message, error.message.sub(/ at \(shader source\):(\d+):\d+\z/, "")
    assert_equal line, $1.to_i, message
  end
end
