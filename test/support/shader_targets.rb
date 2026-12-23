# frozen_string_literal: true

require "open3"
require "tmpdir"

module ShaderTargets
  COMPILERS = {
    "glslangValidator" => ["shader.comp", ->(path) { ["glslangValidator", "-V", path, "-o", "#{path}.spv"] }],
    "naga" => ["shader.wgsl", ->(path) { ["naga", path] }],
    "xcrun" => ["shader.metal", ->(path) { ["xcrun", "metal", "-c", path, "-o", "#{path}.air"] }]
  }.freeze

  def build_shader(fragment, helpers: nil, &functions)
    builder = RLSL::ShaderBuilder.new(:target_agreement)
    builder.uniforms { float :time }
    builder.functions(&functions) if functions
    builder.helpers_source(helpers) if helpers
    builder.fragment_source("|frag_coord, resolution, u|\n#{fragment}")
    builder
  end

  # Checks the color the C target renders, and that every installed GPU
  # compiler accepts the source generated for the same shader.
  def assert_shader_color(expected, fragment, helpers: nil, &functions)
    builder = build_shader(fragment, helpers: helpers, &functions)
    assert_rendered_color(expected, builder)
    assert_gpu_targets_compile(builder)
  end

  def assert_rendered_color(expected, builder)
    buffer = "\0".b * 4
    builder.compile_and_load.render(buffer, 1, 1, time: 0.5)
    blue, green, red, = buffer.bytes
    expected.zip([red, green, blue]).each do |wanted, actual|
      assert_in_delta wanted * 255, actual, 1.01, "rendered #{[red, green, blue]}, expected #{expected.map { |v| v * 255 }}"
    end
  end

  def assert_gpu_targets_compile(builder)
    sources = {
      "glslangValidator" => builder.build_glsl_shader,
      "naga" => builder.build_wgsl_shader,
      "xcrun" => builder.build_metal_shader.msl_source
    }
    sources.each do |compiler, source|
      next unless ShaderTargets.available?(compiler)

      filename, command = COMPILERS.fetch(compiler)
      Dir.mktmpdir("rlsl-target") do |directory|
        path = File.join(directory, filename)
        File.write(path, source)
        output, status = Open3.capture2e(*command.call(path))
        assert status.success?, "#{compiler} rejected:\n#{output}\n#{source}"
      end
    end
  end

  def self.available?(compiler)
    @available ||= Hash.new do |cache, name|
      probe = name == "xcrun" ? %w[xcrun metal --version] : [name, "--version"]
      cache[name] = begin
        Open3.capture2e(*probe).last.success?
      rescue Errno::ENOENT
        false
      end
    end
    @available[compiler]
  end
end
