# frozen_string_literal: true

require_relative "../test_helper"

class RLSLCacheDirTest < Test::Unit::TestCase
  test "cache_dir returns path" do
    dir = RLSL.cache_dir
    assert_kind_of String, dir
    assert dir.end_with?("rlsl/compiled")
  end

  test "shaders compile with a damaged cache and with one that is read-only" do
    omit("needs a cache that a user cannot write to") if Gem.win_platform? || Process.uid.zero?

    script = <<~RUBY
      require "rlsl"
      shader = RLSL.define(:cached) { fragment { |_place, _size, _uniforms| vec3(1.0, 0.5, 0.0) } }
      pixels = "\\0".b * 4
      shader.render(pixels, 1, 1)
      print pixels.bytes.join(" ")
    RUBY
    Dir.mktmpdir do |folder|
      path = File.join(folder, "draw.rb")
      File.write(path, script)
      cache = File.join(folder, "cache")
      Dir.mkdir(cache)
      draw = lambda do
        output, status = Open3.capture2e({ "XDG_CACHE_HOME" => cache }, RbConfig.ruby, "-I#{File.expand_path("../../lib", __dir__)}", path)
        assert status.success?, output
        output
      end
      compiled = -> { Dir.glob(File.join(cache, "rlsl", "**", "cached_*.#{RbConfig::CONFIG["DLEXT"]}")).fetch(0) }
      expected = draw.call
      File.binwrite(compiled.call, "damaged")
      assert_equal expected, draw.call
      assert_operator File.size(compiled.call), :>, 1000, "the damaged file is replaced"

      folders = Dir.glob(File.join(cache, "**", "*")).push(cache).select { |path| File.directory?(path) }
      File.chmod(0o444, *Dir.glob(File.join(cache, "**", "*"), File::FNM_DOTMATCH).select { |path| File.file?(path) })
      File.chmod(0o555, *folders)
      assert_equal expected, draw.call, "a compiled shader needs no new files"
      File.chmod(0o755, *folders)
      FileUtils.rm_rf(File.join(cache, "rlsl"))
      File.chmod(0o555, cache)
      assert_equal expected, draw.call
      assert_empty Dir.children(cache)
    ensure
      File.chmod(0o755, *folders.select { |path| File.directory?(path) }) if folders
    end
  end

  test "the cache is where the environment puts it, and in the temporary folder without a home" do
    Dir.mktmpdir do |folder|
      folder = File.realpath(folder)
      caches = {
        { "XDG_CACHE_HOME" => "#{folder}/xdg", "HOME" => "#{folder}/home" } => "#{folder}/xdg/rlsl/compiled",
        { "XDG_CACHE_HOME" => "", "HOME" => "#{folder}/home" } => "#{folder}/home/.cache/rlsl/compiled",
        { "XDG_CACHE_HOME" => nil, "HOME" => "#{folder}/home" } => "#{folder}/home/.cache/rlsl/compiled",
        { "XDG_CACHE_HOME" => nil, "HOME" => "", "TMPDIR" => folder } => "#{folder}/rlsl/compiled"
      }
      caches.each do |environment, path|
        assert_equal path, ruby(environment, "print RLSL.cache_dir")
        assert_path_exist path
      end
    end
  end

  test "the temporary cache lasts until the process that made it ends" do
    omit("needs fork") unless Process.respond_to?(:fork)

    path = ruby({}, <<~RUBY)
      path = RLSL.temporary_cache_dir
      Process.wait(fork { exit })
      abort "deleted by a child" unless File.directory?(path) && RLSL.temporary_cache_dir == path
      print path
    RUBY
    assert_include File.basename(path), "rlsl"
    assert_path_not_exist path
  end

  test "CACHE_DIR constant is defined" do
    assert_not_nil RLSL::CACHE_DIR
  end

  private

  def ruby(environment, script)
    output, status = Open3.capture2e(environment, RbConfig.ruby, "-I#{File.expand_path("../../lib", __dir__)}", "-rrlsl", "-e", script)
    assert status.success?, output
    output
  end
end
