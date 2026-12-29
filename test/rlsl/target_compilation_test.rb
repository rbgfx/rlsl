# frozen_string_literal: true

require "open3"
require "tmpdir"

require_relative "../test_helper"

class TargetCompilationTest < Test::Unit::TestCase
  test "generated GLSL passes glslangValidator" do
    require_command!("glslangValidator", "REQUIRE_GLSL_COMPILER")

    with_shader_file("shader.comp", generated_glsl) do |path, directory|
      assert_command_success("glslangValidator", "-V", path, "-o", File.join(directory, "shader.spv"))
    end
    with_shader_file("regressions.comp", regression_builder.build_glsl_shader) do |path, directory|
      assert_command_success("glslangValidator", "-V", path, "-o", File.join(directory, "regressions.spv"))
    end
  end

  test "GLSL functions compile in a WebGL program" do
    require_command!("glslangValidator", "REQUIRE_GLSL_COMPILER")

    arrays = RLSL::ShaderBuilder.new(:arrays)
    arrays.uniforms do
      float :gain
      sampler2D :albedo
      sampler2D :unused
    end
    arrays.functions { define :pick, returns: :vec3, params: { index: :int } }
    arrays.helpers_source(<<~RUBY)
      WEIGHTS = [0.25, 1, 0.25]
      COLORS = [vec3(1.0, 0.0, 0.0), vec3(0.5)]

      def pick(index)
        COLORS[index] * WEIGHTS[index] * u.gain
      end
    RUBY
    arrays.fragment_source(<<~RUBY)
      offsets = [vec2(0.0, 1.0), vec2(1.0, 0.0)]
      grid = Array.new(4, 0.5)
      sum = vec3(0.0)
      EDGES = [frag_coord.x, 1.0]
      $gain = EDGES[0] * 0.5
      sum += vec3($gain)
      2.times { |i| sum += pick(i) + texture(u.albedo, offsets[i]).rgb * grid[i] }
      sum + noise(frag_coord)
    RUBY
    [arrays, tuple_builder, regression_builder].each do |builder|
      code = builder.build_glsl_functions(textures: { albedo: "channel", unused: "nothing" })
      assert_not_include code, "nothing"
      program = <<~GLSL
        #version 300 es
        precision highp float;
        precision highp int;
        uniform sampler2D channel;
        out vec4 color;
        #{code}
        void main() {
          u.resolution = vec2(1.0);
          color = vec4(shader_fragment(gl_FragCoord.xy, u.resolution), 1.0);
        }
      GLSL
      with_shader_file("functions.frag", program) { |path| assert_command_success("glslangValidator", path) }
    end
    assert_include arrays.build_glsl_functions, "uniform sampler2D albedo;"
    with_shader_file("arrays.comp", arrays.build_glsl_shader) do |path, directory|
      assert_command_success("glslangValidator", "-V", path, "-o", File.join(directory, "arrays.spv"))
    end
  end

  test "generated WGSL passes Naga validation" do
    require_command!("naga", "REQUIRE_WGSL_COMPILER")

    with_shader_file("shader.wgsl", generated_wgsl) do |path|
      assert_command_success("naga", path)
    end
    with_shader_file("regressions.wgsl", regression_builder.build_wgsl_shader) do |path|
      assert_command_success("naga", path)
    end
  end

  test "WGSL with reassigned fragment aliases passes Naga validation" do
    require_command!("naga", "REQUIRE_WGSL_COMPILER")

    builder = RLSL::ShaderBuilder.new(:mutable_fragment_parameter)
    builder.fragment_source("|coord, size, data|\ncoord = coord / size\nvec3(coord.x, coord.y, 0.0)")
    with_shader_file("mutable-parameter.wgsl", builder.build_wgsl_shader) do |path|
      assert_command_success("naga", path)
    end
  end

  test "generated tuple helpers and assignments pass GLSL and WGSL validation" do
    builder = tuple_builder
    require_command!("glslangValidator", "REQUIRE_GLSL_COMPILER")
    with_shader_file("tuple.comp", builder.build_glsl_shader) do |path, directory|
      assert_command_success("glslangValidator", "-V", path, "-o", File.join(directory, "tuple.spv"))
    end

    require_command!("naga", "REQUIRE_WGSL_COMPILER")
    with_shader_file("tuple.wgsl", builder.build_wgsl_shader) do |path|
      assert_command_success("naga", path)
    end
  end

  test "generated MSL passes the Metal compiler when installed" do
    unless metal_compiler_available?
      flunk("Metal compiler is required") if ENV["REQUIRE_MSL_COMPILER"] == "1"
      omit("Metal compiler is not installed")
    end

    with_shader_file("shader.metal", generated_msl) do |path, directory|
      assert_command_success("xcrun", "metal", "-c", path, "-o", File.join(directory, "shader.air"))
    end
    with_shader_file("tuple.metal", tuple_builder.build_metal_shader.msl_source) do |path, directory|
      assert_command_success("xcrun", "metal", "-c", path, "-o", File.join(directory, "tuple.air"))
    end
    with_shader_file("regressions.metal", regression_builder.build_metal_shader.msl_source) do |path, directory|
      assert_command_success("xcrun", "metal", "-c", path, "-o", File.join(directory, "regressions.air"))
    end
  end

  private

  def shader_builder
    builder = RLSL::ShaderBuilder.new(:compiler_checked)
    builder.uniforms do
      float :time
      bool :enabled
      sampler2D :albedo
    end
    builder.fragment_source(<<~RUBY)
      |fc, size, uniforms|
      uv = fc / size
      sampled = textureLod(uniforms.albedo, uv, 0.0).xyz
      brightness = if uniforms.enabled
                     uniforms.time
                   else
                     1.0
                   end
      sampled * brightness
    RUBY
    builder
  end

  def generated_glsl
    shader_builder.build_glsl_shader
  end

  def generated_wgsl
    # WGSL intentionally rejects expression-level conditionals, so use an
    # equivalent branch-free fixture for its syntax/compiler integration.
    builder = RLSL::ShaderBuilder.new(:compiler_checked_wgsl)
    builder.uniforms do
      float :time
      sampler2D :albedo
    end
    builder.fragment_source(<<~RUBY)
      |fc, size, uniforms|
      uv = fc / size
      textureLod(uniforms.albedo, uv, 0.0).xyz * uniforms.time
    RUBY
    builder.build_wgsl_shader
  end

  def generated_msl
    shader_builder.build_metal_shader.msl_source
  end

  def tuple_builder
    builder = RLSL::ShaderBuilder.new(:tuple_compiler_checked)
    builder.functions do
      define :pair, returns: %i[float float], params: { value: :int }
      define :identity, returns: :float, params: { value: :float }
    end
    builder.helpers_source(<<~RUBY)
      def pair(value)
        [value, value]
      end

      def identity(value)
        value
      end
    RUBY
    builder.fragment_source(<<~RUBY)
      n = 3
      hits = 0
      n.times do
        n -= 1
        hits += 1
      end
      a, b = pair(hits)
      a, b = [b, a]
      converted = identity(hits)
      mixed = hits + 0.5
      scaled = vec3(0.25) * hits
      wrapped = -1.0 % 2 + mod(-1, 2)
      vec3(a, b, hits / 3 + wrapped + mixed + converted) + scaled
    RUBY
    builder
  end

  def regression_builder
    builder = RLSL::ShaderBuilder.new(:mechanism_regressions)
    builder.uniforms { sampler2D :albedo }
    builder.functions do
      define :bump, returns: :float, params: { x: :float }
      define :sample_color, returns: :vec4, params: { tex: :sampler2D, tex_sampler: :float, uv: :vec2 }
    end
    builder.helpers_source(<<~RUBY)
      def bump(x)
        x = x + 1.0
        x
      end

      def sample_color(tex, tex_sampler, uv)
        texture(tex, uv) * tex_sampler
      end
    RUBY
    builder.fragment_source(<<~RUBY)
      root = sqrt(2)
      blended = mix(0, 1, 0.5)
      largest = max(1, 1.5)
      values = [1, 2.5]
      a = 0.25
      b = 0.75
      a, b = [b, a]
      x = 0.0
      i = 1
      x = i
      angle = atan(0.5, 1.0)
      if true
        scoped = 1.0
      end
      scoped = 2.0
      _rlsl_i0 = 0.25
      total = 0.0
      2.times { total = total + _rlsl_i0 }
      for loop_index in 0...2
        loop_index += 1
      end
      sampled = sample_color(u.albedo, 1.0, frag_coord / resolution).xyz
      sampled + -vec3(root + blended + largest + values[1] + a + b + x + angle + scoped + total + bump(x))
    RUBY
    builder
  end

  def with_shader_file(filename, source)
    Dir.mktmpdir("rlsl-shader-compile") do |directory|
      path = File.join(directory, filename)
      File.write(path, source)
      yield path, directory
    end
  end

  def require_command!(command, environment_flag)
    return if command_available?(command)

    flunk("#{command} is required") if ENV[environment_flag] == "1"
    omit("#{command} is not installed")
  end

  def command_available?(command)
    extensions = Gem.win_platform? ? ENV.fetch("PATHEXT", ".EXE").split(";") : [""]
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? do |directory|
      extensions.any? { |extension| File.executable?(File.join(directory, "#{command}#{extension.downcase}")) ||
        File.executable?(File.join(directory, "#{command}#{extension.upcase}")) }
    end
  end

  def metal_compiler_available?
    return false unless command_available?("xcrun")

    _output, status = Open3.capture2e("xcrun", "metal", "--version")
    status.success?
  end

  def assert_command_success(*command)
    output, status = Open3.capture2e(*command)
    assert status.success?, "#{command.join(' ')} failed:\n#{output}"
  end
end
