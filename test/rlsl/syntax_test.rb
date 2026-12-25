# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class SyntaxTest < Test::Unit::TestCase
  include ShaderTargets

  test "next skips the rest of an iteration in every loop form" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      r = 0.0
      4.times do |i|
        next if i == 1
        r += i == 3 ? 0.25 : 0.0
      end
      g = 0.0
      for i in 0..3
        i += 1
        next if i > 2
        g += 0.25
      end
      b = 0.0
      n = 0
      while n < 6
        n += 1
        if n % 2 == 0
          next
        end
        b += 0.25
      end
      vec3(r, g, b)
    RUBY
  end

  test "until, loop, and Range#each repeat their body" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      r = 0.0
      until r > 0.2
        r += 0.125
      end
      g = 0.0
      n = 0
      loop do
        n += 1
        next if n == 2
        g += 0.25
        break if n >= 3
      end
      b = 0.0
      (-1..1).each do |i|
        (0...2).each { |j| b += (i + 1) * j * 0.25 }
      end
      vec3(r, g, b)
    RUBY
  end

  test "loops accept it and numbered parameters" do
    assert_shader_color([0.75, 0.625, 0.875], <<~RUBY)
      r = 0.0
      4.times { it.times { r += it * 0.1875 } }
      g = 0.0
      (1..2).each { g += _1 * 0.125 }
      [0.125, 0.125].each { g += it }
      b = 0.0
      [0.25, 0.125].each_with_index { b += _1 * (_2 + 1) }
      3.times do
        next if it == 0
        b += it * 0.125 if it < 9
      end
      vec3(r, g, b)
    RUBY
  end

  test "a loop over anything but a range with two bounds is rejected" do
    {
      "[1.0].map { |x| x }" => "Blocks are only supported for Integer#times, each, Array#each_with_index, and loop",
      "(0..).each { |x| x }" => "A loop over a range needs both bounds",
      "for x in [1.0]\n  x\nend" => "for only supports ranges, such as 0...4"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) { build_shader("#{source}\nvec3(0.0)").build_glsl_shader }
      assert_include error.message, message
    end
  end

  test "case selects a branch by value and by range" do
    helpers = <<~RUBY
      def pick(i)
        case i
        when 0 then vec2(0.0)
        when 1, 2 then vec2(0.25, 0.5)
        else vec2(1.0)
        end
      end
    RUBY
    fragment = <<~RUBY
      a = pick(2)
      case a.x * 2.0
      when 0.0...0.5 then level = 0.125
      when 0.5..0.75
        scale = 0.5
        level = scale * 0.75
      else level = 1.0
      end
      extra = case
              when u.time > 1.0 then 1.0
              when u.time > 0.25 then 0.375
              else 0.0
              end
      case 3
      when ..2 then extra = 9.0
      when 4.. then extra = 8.0
      end
      vec3(a.x, a.y, level + extra)
    RUBY
    assert_shader_color([0.25, 0.5, 0.75], fragment, helpers: helpers) do
      define :pick, returns: :vec2, params: { i: :int }
    end
  end

  test "one value can be assigned to several variables" do
    assert_shader_color([0.25, 0.5, 0.5], <<~RUBY)
      r = g = b = 0.25
      g = b = r * 2.0
      if u.time > 0.0
        s = t = 1.0
      else
        s = t = 0.0
      end
      vec3(r, g, b) * s * t
    RUBY
  end

  test "variables that only the later branches share are declared" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      if u.time > 0.9
        r = 1.0
      elsif u.time > 0.4
        half = 0.125
        r = half * 2.0
      else
        half = 0.5
        r = half
      end
      case 2
      when 0 then g = 1.0
      when 1
        part = 1.0
        g = part
      else
        part = 0.25
        g = part * 2.0
      end
      vec3(r, g, 0.75)
    RUBY
  end

  test "next is rejected outside loops and with a value" do
    error = assert_raise(RLSL::ParseError) do
      build_shader("next vec3(1.0) if u.time > 0.0\nvec3(0.0)").build_glsl_shader
    end
    assert_include error.message, "Invalid next"

    error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) do
      build_shader("2.times { next 1 }\nvec3(0.0)").build_glsl_shader
    end
    assert_include error.message, "next cannot pass a value to a loop"
  end

  test "integer powers keep the sign of a negative base" do
    assert_shader_color([0.25, 0.875, 0.75], <<~RUBY)
      x = u.time - 1.0
      n = 3
      vec3(x ** 2, x ** 3 + 1.0, x ** n + 0.875)
    RUBY
  end

  test "integer modulo truncates on every target" do
    source = <<~RUBY
      n = 1
      a = (n - 8) % 3
      vec3(a + 1.25, (n + 4) % (n + 2) * 0.25, 0.75)
    RUBY

    assert_shader_color([0.25, 0.5, 0.75], source)
    assert_include build_shader(source).build_glsl_shader, "int a = ((n - 8) - (n - 8) / 3 * 3);"
  end

  test "negating a negative number is valid on every target" do
    fragment = "x = --0.25\ni = 1 - --2\nvec3(x, -(-0.5), float(i + 2))"
    assert_shader_color([0.25, 0.5, 1.0], fragment)
    %i[build_glsl_shader build_wgsl_shader build_metal_shader].each do |target|
      shader = build_shader(fragment).public_send(target)
      assert_not_include shader.respond_to?(:msl_source) ? shader.msl_source : shader, "--"
    end
  end

  test "powers bind tighter than negation and multiplication" do
    assert_shader_color([0.75, 0.5, 0.125], <<~RUBY)
      a = -u.time ** 2 + 1.0
      b = 2.0 * u.time ** 2
      c = u.time
      c **= 3
      vec3(a, b, c)
    RUBY
  end

  test "powers apply to vectors, integers, and constants" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY, helpers: "SCALE = 0.5 ** 2\nBIG = 2.0 ** 5")
      i = 2
      a = vec3(0.5, -0.5, 2.0) ** 2
      b = vec3(0.25, 0.25, 0.0) ** 0.5
      c = i ** 5 / BIG
      vec3(a.x * c, b.y, a.z * SCALE - SCALE)
    RUBY
  end

  test "powers of incompatible types are rejected" do
    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("2.0 ** vec3(1.0)").build_glsl_shader }

    assert_include error.message, "Cannot raise float to the power of vec3"
  end

  test "one component of a local vector can be assigned" do
    half_and_shift = <<~RUBY
      def shift(p)
        p.x = p.x * 0.5
        p.y += 0.25
        p
      end
    RUBY
    fragment = <<~RUBY
      p = vec3(0.5, 0.25, 0.0)
      p.b = 1
      p.z -= 0.25 if u.time > 0.0
      q = shift(p.xy)
      frag_coord.x = 0.5
      p.x = q.x * frag_coord.x * 2.0
      p.y = q.y
      p
    RUBY
    assert_shader_color([0.25, 0.5, 0.75], fragment, helpers: half_and_shift) do
      define :shift, returns: :vec2, params: { p: :vec2 }
    end
  end

  test "several components of a local vector can be assigned" do
    turn = <<~RUBY
      def turn(p)
        p.yx *= mat2(0.0, 1.0, -1.0, 0.0)
        p.xy
      end
    RUBY
    fragment = <<~RUBY
      p = vec4(0.5, 0.25, 0.75, 0.0)
      p.xy = p.yx
      p.stp *= 2.0
      p.zw -= vec2(0.75, 0.0) if u.time > 0.0
      p.xyz *= 0.5
      q = turn(vec2(0.25, 0.5))
      p.y += q.x + 0.5
      frag_coord.xy = q
      p.z += frag_coord.y + 0.125
      p.xyz
    RUBY
    assert_shader_color([0.25, 0.5, 0.75], fragment, helpers: turn) do
      define :turn, returns: :vec2, params: { p: :vec2 }
    end
  end

  test "assignments that cannot be translated are rejected" do
    {
      "u.time = 1.0" => "Only components and elements of local variables can be assigned",
      "C = vec3(1.0)\nC.x = 1.0" => "Only components and elements of local variables can be assigned",
      "p = vec3(0.0)\np.xx = vec2(1.0)" => "Cannot assign to xx, which repeats a component",
      "vec3(x = 1.0)" => "An assignment or a loop cannot be used as a value",
      "x = 0.0\ny = x += 1.0" => "An assignment or a loop cannot be used as a value",
      "x = 0.0\nwhile (x += 1.0) < 3.0\nend" => "An assignment or a loop cannot be used as a value",
      "p = vec3(0.0)\np.width = 1.0" => "Cannot assign to width, which is not a vector component",
      "p = vec3(0.0)\np.x, b = [1.0, 2.0]" => "Multiple assignment only supports local variables"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) do
        build_shader("#{source}\nvec3(0.0)").build_glsl_shader
      end
      assert_include error.message, message
    end

    error = assert_raise(RLSL::Prism::SignatureError) do
      build_shader("p = vec3(0.0)\np.x = vec2(1.0)\np").build_glsl_shader
    end
    assert_include error.message, "Cannot assign vec2 to p.x (float)"

    error = assert_raise(RLSL::Prism::SignatureError) do
      build_shader("p = vec3(0.0)\np.xy = 1.0\np").build_glsl_shader
    end
    assert_include error.message, "Cannot assign float to p.xy (vec2)"
  end
end
