# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shader_targets"

class VoronoiTest < Test::Unit::TestCase
  include ShaderTargets

  test "voronoi gives the distances to the two nearest points and the value of the cell" do
    [[3.25, -2.5], [0.125, 7.875], [-41.0, 12.5], [2.5, 0.75, -1.25], [-0.5, 3.0, 8.625]].each do |position|
      assert_shader_color(voronoi(position), "voronoi(vec#{position.length}(#{position.join(", ")})) * vec3(0.5, 0.5, 1.0)")
    end
  end

  test "voronoi works next to noise and in helpers" do
    helpers = "def edge(p)\n  v = voronoi(p)\n  v.y - v.x + noise(p) * 0.0\nend"
    near, second = voronoi([3.25, -2.5])

    assert_shader_color([second - near] * 3, "vec3(edge(vec2(3.25, -2.5)) * 0.5)", helpers: helpers) do
      define :edge, returns: :float, params: { p: :vec2 }
    end
  end

  test "a helper named voronoi replaces it, and wrong arguments are reported" do
    builder = build_shader("vec3(voronoi(0.5))", helpers: "def voronoi(x)\n  x * 0.5\nend") do
      define :voronoi, returns: :float, params: { x: :float }
    end
    assert_rendered_color([0.25] * 3, builder)
    assert_not_include builder.build_glsl_shader, "rlsl_voronoi"

    error = assert_raise(RLSL::Prism::SignatureError) { build_shader("voronoi(0.5)").build_glsl_shader }
    assert_include error.message, "expected vec2 or vec3, got float"
  end

  private

  # Half of the two smallest distances and the value of the nearest cell. It searches a wider area than the shader.
  def voronoi(position)
    offsets = [(-2..2).to_a] * position.length
    points = offsets.first.product(*offsets.drop(1)).map do |offset|
      cell = position.zip(offset).map { |at, step| at.floor + step }
      x, y, z = [*cell, 0]
      point = cell.each_with_index.map { |low, axis| low + 0.05 + 0.9 * random(x, y, z + (axis + 1) * 1000) }
      [Math.sqrt(point.zip(position).sum { |a, b| (a - b)**2 }), random(x, y, z + 4000)]
    end
    (nearest, value), (second, _) = points.min_by(2, &:first)
    [nearest / 2, second / 2, value]
  end

  # The random value of a cell, calculated with Ruby's integers.
  def random(x, y, z)
    n = int32(x * 374761393 + y * 668265263 + z * 1440662683)
    n = int32((n ^ ((n >> 15) & 0x1ffff)) * 739982445)
    n = int32((n ^ ((n >> 12) & 0xfffff)) * 695872825)
    ((n ^ ((n >> 15) & 0x1ffff)) & 0xffffff) / 16777215.0
  end

  def int32(value)
    (value + 2**31) % 2**32 - 2**31
  end
end
