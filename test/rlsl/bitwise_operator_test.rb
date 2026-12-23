# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class BitwiseOperatorTest < Test::Unit::TestCase
  include ShaderTargets

  test "bitwise operators follow Ruby precedence" do
    assert_shader_color([10, 2, 1].map { |value| value / 255.0 }, <<~RUBY)
      i = int(u.time * 2.0)
      vec3(~i & 15 | i << 2 ^ 4, 64 >> i + 4, float(i & 1 == 1)) / 255.0
    RUBY
  end

  test "shifts keep the sign and compound assignment works" do
    assert_shader_color([240, 128, 7].map { |value| value / 255.0 }, <<~RUBY)
      i = int(u.time * 2.0)
      n = i
      n <<= 1
      n |= 5
      vec3((-i << 8 >> 4) & 255, (i << 31 >> 24) & 255, n) / 255.0
    RUBY
  end

  test "hexadecimal literals set all 32 bits" do
    assert_shader_color([0x9e, 0xb9, 255].map { |value| value / 255.0 }, <<~RUBY, helpers: "MIX = 0x9e3779b9\nFLAG = 1 << 4")
      i = int(u.time * 2.0) - 1
      vec3(((i ^ MIX) >> 24) & 0xff, (i ^ MIX) & 0xff, (i ^ 0xffffffff) & (FLAG * 16 - 1)) / 255.0
    RUBY
  end

  test "an integer hash wraps to 32 bits on every target" do
    wrap = ->(value) { (value + 2**31) % 2**32 - 2**31 }
    n = wrap.(wrap.(57 << 13) ^ 57)
    n = wrap.(n * wrap.(n * wrap.(n * 15731) + 789221) + 1376312589)

    helpers = <<~RUBY
      def hash(value)
        n = (value << 13) ^ value
        n * (n * n * 15731 + 789221) + 1376312589
      end
    RUBY
    assert_shader_color([n & 255, (n >> 8) & 255, (n >> 23) & 255].map { |value| value / 255.0 }, <<~RUBY, helpers: helpers) do
      n = hash(int(u.time * 114.0))
      vec3(n & 255, (n >> 8) & 255, (n >> 23) & 255) / 255.0
    RUBY
      define :hash, returns: :int, params: { value: :int }
    end
  end

  test "literals above the signed range stay positive as floats" do
    assert_shader_color([0.75, 0.75, 0.75], "x = 3000000000 * 0.00000000025\nvec3(x)")
  end

  test "bitwise operators reject anything but integers" do
    {
      "vec3(1.5 & 1)" => "Cannot apply & to float and int; both must be integers",
      "vec3((1 < 2) | (2 < 3))" => "Cannot apply | to bool and bool; both must be integers",
      "vec3(~0.5)" => "Cannot apply ~ to float"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader(source).build_glsl_shader }
      assert_include error.message, message
    end
  end
end
