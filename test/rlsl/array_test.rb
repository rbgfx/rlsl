# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class ArrayTest < Test::Unit::TestCase
  include ShaderTargets

  test "elements of arrays and vectors can be assigned" do
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY)
      a = [0.0, 0.0, 0.125]
      a[0] = 0.25
      last = a.length - 1
      a[last] *= 2.0
      points = Array.new(2, vec3(0.0))
      points.length.times { |i| points[i][2] = 0.5 }
      points[last - 1].xy = vec2(a[0], 0.375)
      color = vec3(0.0)
      3.times { |i| color[i] += points[1][i] * 2.0 - a[0] }
      color
    RUBY
  end

  test "a helper sorts an array" do
    median = <<~RUBY
      def median(seed)
        v = Array.new(5, 0.0)
        v.length.times { |i| v[i] = ((i * 2 + 1) % 5) * seed }
        v.length.times do |i|
          (i + 1...v.length).each do |j|
            if v[j] < v[i]
              swapped = v[i]
              v[i] = v[j]
              v[j] = swapped
            end
          end
        end
        v[2]
      end
    RUBY
    assert_shader_color([0.5, 0.5, 0.5], "vec3(median(0.25))", helpers: median) do
      define :median, returns: :float, params: { seed: :float }
    end
  end

  test "each and each_with_index visit the elements of an array" do
    helpers = <<~RUBY
      WEIGHTS = [0.25, 0.5]
      def total(scale)
        sum = 0.0
        WEIGHTS.each { |weight| sum += weight * scale }
        sum
      end
    RUBY
    assert_shader_color([0.25, 0.5, 0.75], <<~RUBY, helpers: helpers) { define :total, returns: :float, params: { scale: :float } }
      r = 0.0
      [0.125, 0.5, 0.125].each do |x|
        next if x > 0.25
        x *= 2.0
        r += x * 0.5
      end
      g = 0.0
      [1, 2].each_with_index { |x, i| [0.125].each { g += (x + i) * 0.125 } }
      offsets = [vec2(0.0), vec2(0.0)]
      offsets.each_with_index { |_, i| offsets[i] = vec2(i * 0.125) }
      vec3(r, g, total(1.0)) + vec3(offsets[1], 0.0) - vec3(0.125, 0.125, 0.0)
    RUBY
  end

  test "an index outside of an array stays inside the array in native shaders" do
    builder = build_shader(<<~RUBY)
      a = [0.25, 0.5]
      far = int(u.time * 2000000000.0)
      a[far] = 0.75
      a[-far] = 0.5
      vec3(a[-far], a[far], a[1])
    RUBY
    assert_rendered_color([0.5, 0.75, 0.75], builder)
  end

  test "large tables of numbers give the same code and lines as other arrays" do
    [%w[3 -7], %w[0.5 -1.25e-06], ["vec2(0.5, -1.0)", "vec2( 2.5,3.0 )"], ["vec4(0.0, 1.0, 2.0, 3.0)", "vec4(-1.5, 0.25, 4.0, 1.0)"]].each do |rows|
      # Tables with a comma at the end are parsed like all other code.
      table, other = ["", ","].map { |comma| "TABLE = [\n  #{(rows * 50).join(",\n  ")}#{comma}\n]\nLAST = " }
      RLSL::Prism::Transpiler::TARGETS.each_key do |target|
        codes = [table, other].map { |source| RLSL::Prism::Transpiler.new.transpile_helpers_source("#{source}2.0", target).gsub(/\s/, "") }
        assert_equal codes.last, codes.first
      end
      error = assert_raise(RLSL::Prism::SignatureError) { RLSL::Prism::Transpiler.new.transpile_helpers_source("#{table}MISSING", :c) }
      assert_include error.message, ":103"
    end
  end

  test "arrays that a target cannot represent are rejected" do
    {
      "a = [0.0]\na[1] = 1.0" => "Index 1 is outside an array of 1 elements",
      "a = [0.0]\nvec3(a[-1])" => "Index -1 is outside an array of 1 elements",
      "a = [0]\na[0] = 0.5" => "Cannot assign float to a[] (int)",
      "a = [0.0]\nb = a" => "Cannot assign an array to b",
      "a = [0.0]\na = [1.0]" => "Cannot assign an array to a",
      "if u.time > 0.0\n  a = [0.0]\nelse\n  a = [1.0]\nend" => "Cannot assign an array to a",
      "m = mat2(1.0)\nm[0][1] = 0.5" => "Cannot assign to an element of m (mat2)"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::SignatureError) { build_shader("#{source}\nvec3(0.0)").build_glsl_shader }
      assert_include error.message, message
    end
    {
      "a = []" => "An array needs at least one element",
      "a = [0.0]\na[0, 1] = 1.0" => "An element is assigned with one index",
      "a = Array.new(3)" => "Array.new needs a positive literal size and a value"
    }.each do |source, message|
      error = assert_raise(RLSL::Prism::UnsupportedSyntaxError) { build_shader("#{source}\nvec3(0.0)").build_glsl_shader }
      assert_include error.message, message
    end
  end
end
