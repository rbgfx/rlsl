# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class TargetOutputTest < Test::Unit::TestCase
  include ShaderTargets

  UNIFORMS = { time: :float, count: :int, on: :bool, first: :sampler2D, second: :sampler2D }.freeze

  test "powers with a whole exponent keep the sign on every target" do
    {
      "u.time ** (3)" => "(u.time * u.time * u.time)",
      "u.time ** 1" => "(u.time)",
      "u.time ** 4" => "(u.time * u.time * u.time * u.time)",
      "u.time ** 6" => "pow(abs(u.time), float(6))",
      "u.time ** 5" => "(pow(abs(u.time), float(5)) * sign(u.time))",
      "u.time ** 0" => "pow(abs(u.time), float(0))",
      "u.time ** 2.0" => "pow(u.time, 2.0)",
      "u.time ** u.count" => "(pow(abs(u.time), float(u.count)) * mix(1.0, sign(u.time), float((u.count) & 1)))"
    }.each { |source, code| assert_equal "return vec3(#{code});\n", transpile("vec3(#{source})", :glsl), source }
  end

  test "textures are read with the level that each target needs" do
    fragment = "a = texture(u.first, frag_coord)\nb = textureLod(u.second, frag_coord, u.count)\nvec3(a.xy + textureSize(u.second), b.x)"

    assert_equal <<~GLSL, transpile(fragment, :glsl)
      vec4 a = textureLod(first, frag_coord, 0.0);
      vec4 b = textureLod(second, frag_coord, float(u.count));
      return vec3(a.xy + vec2(textureSize(second, 0)), b.x);
    GLSL
    assert_equal <<~WGSL, transpile(fragment, :wgsl)
      let a: vec4<f32> = textureSampleLevel(first, first_sampler, frag_coord, 0.0);
      let b: vec4<f32> = textureSampleLevel(second, second_sampler, frag_coord, f32(u.count));
      return vec3<f32>(a.xy + vec2<f32>(textureDimensions(second)), b.x);
    WGSL
    assert_equal <<~MSL, transpile(fragment, :msl)
      float4 a = first.sample(rlsl_texture_sampler, frag_coord);
      float4 b = second.sample(rlsl_texture_sampler, frag_coord, level(float(u.count)));
      return float3(a.xy + float2(second.get_width(), second.get_height()), b.x);
    MSL
  end

  test "vectors are equal when all components are, and differ when any does" do
    fragment = "p = vec2(u.time)\nvec3(p == frag_coord ? 1.0 : 0.0, p != frag_coord ? 1.0 : 0.0, 0.0)"

    assert_include transpile(fragment, :msl), "(all(p == frag_coord) ? 1.0 : 0.0), (any(p != frag_coord) ? 1.0 : 0.0)"
    assert_include transpile(fragment, :wgsl), "select(0.0, 1.0, all(p == frag_coord)), select(0.0, 1.0, any(p != frag_coord))"
    assert_include transpile(fragment, :glsl), "((p == frag_coord) ? 1.0 : 0.0), ((p != frag_coord) ? 1.0 : 0.0)"
  end

  test "truth values are whole numbers in the uniforms of WGSL and MSL" do
    fragment = "vec3(u.on ? 1.0 : 0.0)"

    assert_include transpile(fragment, :wgsl), "(u.on != 0)"
    assert_include transpile(fragment, :msl), "(u.on != 0)"
    assert_include transpile(fragment, :glsl), "(u.on ? 1.0 : 0.0)"
  end

  test "WGSL chooses between matrices with a statement" do
    fragment = "m = u.on ? mat2(u.time) : mat2(1.0, 2.0, 3.0, 4.0)\nvec3(m * vec2(1.0), 0.0)"

    assert_equal <<~WGSL, transpile(fragment, :wgsl)
      var m: mat2x2<f32>;
      if ((u.on != 0)) {
        m = (mat2x2<f32>(1.0, 0.0, 0.0, 1.0) * u.time);
      } else {
        m = mat2x2<f32>(1.0, 2.0, 3.0, 4.0);
      }
      return vec3<f32>(m * vec2<f32>(1.0), 0.0);
    WGSL
    assert_rejected("vec3((u.on ? mat2(1.0) : mat2(2.0)) * vec2(1.0), 0.0)", {
      wgsl: "WGSL conditional expressions inside a larger expression cannot choose between matrices; assign the conditional to a variable first"
    })
  end

  test "integers have 32 bits" do
    fragment = "vec3(float(0xffffffff), float(0x80000000), float(0x7fffffff))"

    assert_include transpile(fragment, :c), "(float)((int)4294967295u), (float)((int)2147483648u), (float)(2147483647)"
    assert_include transpile("vec3(float(-2147483648))", :glsl), "float(-2147483648)"
    { "0x100000000" => 2**32, "-2147483649" => -2**31 - 1 }.each do |source, value|
      message = "#{value} does not fit in the 32 bits of an integer; write #{value}.0 for a float"
      assert_rejected("vec3(float(#{source}))", { c: message, glsl: message, wgsl: message, msl: message })
    end
    assert_nothing_raised { transpile("vec3(4294967296.0)", :glsl) }
  end

  test "a loop that changes its variable counts with another one" do
    fragment = "sum = 0\n(1..4).each do |i|\n  i += 1\n  sum += i\nend\nu.count.times { |j| j, sum = sum, j }\nvec3(sum)"

    assert_equal <<~GLSL, transpile(fragment, :glsl)
      int sum = 0;
      for (int _rlsl_i0 = 1; _rlsl_i0 <= 4; _rlsl_i0++) {
        int i = _rlsl_i0;
        i = i + (1);
        sum = sum + (i);
      }
      int _rlsl_end4 = u.count;
      for (int _rlsl_i1 = 0; _rlsl_i1 < _rlsl_end4; _rlsl_i1++) {
        int j = _rlsl_i1;
        int _rlsl_value2 = sum;
        int _rlsl_value3 = j;
        j = _rlsl_value2;
        sum = _rlsl_value3;
      }
      return vec3(float(sum));
    GLSL
  end

  test "temporary names keep clear of the names in the shader" do
    glsl = transpile("_rlsl_end0 = 2\n_rlsl_end1 = 3\nu.count.times { |i| _rlsl_end0 += i }\nvec3(_rlsl_end0 + _rlsl_end1)", :glsl)

    assert_include glsl, "int _rlsl_end2 = u.count;"
  end

  test "conditions that chain return a value from every branch" do
    chain = "if u.time > 1.0\n  vec3(1.0)\nelsif u.time > 0.5\n  vec3(0.5)\nelsif u.on\n  vec3(0.25)\nelse\n  vec3(0.0)\nend"

    assert_equal <<~GLSL, transpile(chain, :glsl)
      if (u.time > 1.0) {
        return vec3(1.0);
      } else if (u.time > 0.5) {
        return vec3(0.5);
      } else if (u.on) {
        return vec3(0.25);
      } else {
        return vec3(0.0);
      }
    GLSL
    assert_equal <<~GLSL, transpile("x = 0.0\nunless u.on\n  x = 1.0\nelse\n  x = 2.0\n  x += 1.0\nend\nvec3(x)", :glsl)
      float x = 0.0;
      if (!u.on) {
        x = 1.0;
      } else {
        x = 2.0;
        x = x + (1.0);
      }
      return vec3(x);
    GLSL
  end

  test "a shader can end with an assignment" do
    assert_equal "vec3 color = vec3(1.0);\nreturn color;\n", transpile("color = vec3(1.0)", :glsl)
    assert_equal "vec3 color = vec3(1.0);\ncolor = vec3(2.0);\nreturn color;\n", transpile("color = vec3(1.0)\ncolor = vec3(2.0)", :glsl)
  end

  test "only the needed parentheses are written" do
    {
      "1.0 - (2.0 - u.time)" => "1.0 - (2.0 - u.time)",
      "(1.0 + u.time) * 2.0" => "(1.0 + u.time) * 2.0",
      "1.0.+(u.time).*(2.0)" => "(1.0 + u.time) * 2.0",
      "2.0.*(1.0.+(u.time))" => "2.0 * (1.0 + u.time)",
      "1.0.-(2.0.-(u.time))" => "1.0 - (2.0 - u.time)",
      "1.0.-(2.0.*(u.time))" => "1.0 - 2.0 * u.time",
      "-(-u.time)" => "-(-u.time)",
      "-(u.time + 1.0)" => "-(u.time + 1.0)"
    }.each { |source, code| assert_equal "float x = #{code};\n", transpile("x = #{source}\nvec3(x)", :glsl).lines.first, source }
  end

  test "constants that need a calculation are not static in C and MSL" do
    helpers = "SCALE = vec3(1.0, 2.0, 3.0)\nTABLE = [1, 2.5]\nGRAY = vec3(0.5)\nNEGATIVE = -vec3(1.0)\nEDGE = SCALE * 2.0\nHALF = 1.0 / 2.0\n$steps = 3"

    assert_equal <<~C, transpile_helpers(helpers, :c)
      static const vec3 SCALE = {1.0f, 2.0f, 3.0f};
      static const float TABLE[2] = {1, 2.5f};
      static const vec3 GRAY = {0.5f, 0.5f, 0.5f};
      #define NEGATIVE (vec3_mul_scalar(vec3_splat(1.0f), -1.0f))
      #define EDGE (vec3_mul_scalar(SCALE, 2.0f))
      static const float HALF = 1.0f / 2.0f;
      static int steps = 3;
    C
    assert_equal <<~GLSL, transpile_helpers(helpers, :glsl)
      const vec3 SCALE = vec3(1.0, 2.0, 3.0);
      const float TABLE[2] = float[](float(1), 2.5);
      const vec3 GRAY = vec3(0.5);
      const vec3 NEGATIVE = -vec3(1.0);
      const vec3 EDGE = SCALE * 2.0;
      const float HALF = 1.0 / 2.0;
      int steps = 3;
    GLSL
    assert_equal <<~WGSL, transpile_helpers(helpers, :wgsl)
      const SCALE: vec3<f32> = vec3<f32>(1.0, 2.0, 3.0);
      const TABLE: array<f32, 2> = array<f32, 2>(f32(1), 2.5);
      const GRAY: vec3<f32> = vec3<f32>(0.5);
      const NEGATIVE: vec3<f32> = -vec3<f32>(1.0);
      const EDGE: vec3<f32> = SCALE * 2.0;
      const HALF: f32 = 1.0 / 2.0;
      var<private> steps: i32 = 3;
    WGSL
  end

  test "constants in a fragment are local" do
    assert_include transpile("EDGE = vec3(u.time)\nEDGE", :msl), "const float3 EDGE = float3(u.time);"
    assert_equal "vec3 EDGE = vec3(u.time);\nreturn EDGE;\n", transpile("EDGE = vec3(u.time)\nEDGE", :glsl)
    assert_include transpile("EDGE = vec3(u.time)\nEDGE", :wgsl), "let EDGE: vec3<f32> = vec3<f32>(u.time);"
    assert_include transpile("EDGE = vec3(1.0)\nEDGE", :wgsl), "const EDGE: vec3<f32> = vec3<f32>(1.0);"
  end

  test "names the argument, the type, and the number of components that do not fit" do
    all = ->(message) { %i[c glsl wgsl msl].to_h { |target| [target, message] } }
    {
      "vec3(1.0, 2.0)" => all.call("vec3(float, float) has 2 components instead of 3"),
      "vec3()" => all.call("Wrong number of arguments for vec3: expected 1..3, got 0"),
      "vec3(mix(1.0, 2.0))" => all.call("Wrong number of arguments for mix: expected 3, got 2"),
      "vec3(atan())" => all.call("Wrong number of arguments for atan: expected 1..2, got 0"),
      "vec3(length(1.0, 2.0))" => all.call("Wrong number of arguments for length: expected 1, got 2"),
      "vec3(frag_coord.xyz)" => all.call("Invalid swizzle \"xyz\" for vec2"),
      "vec3(u.time.xy, 1.0)" => all.call("Invalid swizzle \"xy\" for float"),
      "vec3(u.time.x)" => all.call("Invalid component \"x\" for float"),
      "vec3(u.time.glow)" => all.call("Unknown field \"glow\" for float"),
      "vec3(length(u.time.flor))" => all.call("Unknown field \"flor\" for float (did you mean floor?)"),
      "vec3(TAO)" => all.call("Unknown constant TAO (did you mean TAU?)"),
      "mat3(1.0) * vec2(1.0)" => all.call("Matrix/vector size mismatch for *: mat3 and vec2"),
      "vec2(1.0) * mat3(1.0)" => all.call("Vector/matrix size mismatch for *: vec2 and mat3"),
      "x = u.on ? 1.0 : vec2(1.0)\nvec3(x, 1.0)" => all.call("Conditional branches have incompatible types: float and vec2"),
      "x += 1.0\nvec3(x)" => all.call("Operator assignment requires an initialized variable: x"),
      "a, *b = [1.0, 2.0]\nvec3(a)" => all.call("Splat multiple assignment is not supported"),
      "a, b = u.time\nvec3(a)" => all.call("Cannot split float into 2 variables; assign its components, as in x, y = p.x, p.y"),
      "x = 1\nx, y = 2.5, 3\nvec3(x, y, 1)" => all.call("Cannot assign float to x (int)"),
      "a = [1.0, 2.0]\na == a ? vec3(1.0) : vec3(0.0)" =>
        { c: "Cannot compare whole arrays on C; compare their elements", wgsl: "Cannot compare whole arrays on WGSL; compare their elements" },
      "(mat3(1.0) - 1.0) * vec3(1.0)" => { c: "mat3 - float is not supported on C", msl: "mat3 - float is not supported on MSL" },
      "(1.0 / mat3(1.0)) * vec3(1.0)" => { c: "float / mat3 is not supported on C", wgsl: "float / mat3 is not supported on WGSL" },
      "vec3(vec4(vec3(1.0), 1.0, 2.0))" => all.call("vec4(vec3, float, float) has 5 components instead of 4"),
      "vec4(vec3(1.0), vec2(2.0)).xyz" => { c: "vec4(vec3, vec2) has 5 components instead of 4" }
    }.each { |fragment, messages| assert_rejected(fragment, messages) }
    assert_equal "return vec4(vec3(1.0), vec2(2.0)).xyz;\n", transpile("vec4(vec3(1.0), vec2(2.0)).xyz", :glsl)
    assert_equal "mat3 m = mat3(1.0) - 1.0;\n", transpile("m = mat3(1.0) - 1.0\nm * vec3(1.0)", :glsl).lines.first
  end

  test "swapped variables and mixed numbers keep the type of the variable" do
    assert_shader_color([0.5, 0.25, 0.0], "x = 0.25\ny = 0.5\nx, y = y, x\nz = 1.0\nz, w = 0, 1\nvec3(x, y, z)")
    assert_shader_color([1.0, 0.0, 1.0], "whole = [1, 0]\nx = 0.5\nx, y = whole\nz = 0.5\nw, z = pair(2)\nvec3(x, y, z)", helpers: "def pair(a)\n  [a, 1]\nend") do
      define :pair, returns: %i[int int], params: { a: :int }
    end
  end

  private

  def transpile(fragment, target)
    RLSL::Prism::Transpiler.new(UNIFORMS, {}, fragment_type: :vec3).transpile_source("|frag_coord, resolution, u|\n#{fragment}", target)
  end

  def transpile_helpers(helpers, target)
    RLSL::Prism::Transpiler.new(UNIFORMS, {}).transpile_helpers_source(helpers, target)
  end

  def assert_rejected(fragment, messages)
    messages.each do |target, message|
      error = assert_raise_kind_of(RLSL::Error, "#{target}: #{fragment}") { transpile(fragment, target) }
      assert_equal message, error.message.sub(/ at \(shader source\):\d+:\d+\z/, ""), "#{target}: #{fragment}"
    end
  end
end
