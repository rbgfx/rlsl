# frozen_string_literal: true

require "digest"
require "open3"
require "shellwords"

module RLSL
  class ShaderBuilder
    class NativeExtensionCompiler
      Artifact = Struct.new(:ext_name, :directory, :file, keyword_init: true)
      LOCK_NAME = ".build.lock"
      UNUSED_SECONDS = 30 * 24 * 60 * 60
      private_constant :LOCK_NAME, :UNUSED_SECONDS

      def initialize(
        shader_name,
        cache_dir: RLSL.cache_dir,
        ruby_bin: RbConfig.ruby,
        dylib_ext: RbConfig::CONFIG["DLEXT"],
        make_command: RbConfig::CONFIG["MAKE"] || "make",
        fast_math: false
      )
        @shader_name = RLSL.validate_shader_name!(shader_name)
        @cache_dir = cache_dir
        @ruby_bin = ruby_bin
        @dylib_ext = dylib_ext
        @make_command = Shellwords.split(make_command)
        @fast_math = fast_math
      end

      # With again, it replaces a compiled shader that does not load.
      def build(c_code, ext_name: nil, again: false)
        resolved_ext_name = ext_name || declared_extension_name(c_code) || extension_name_for(c_code)
        artifact = artifact_for(c_code, ext_name: resolved_ext_name)
        FileUtils.mkdir_p(artifact.directory)
        lock_path = File.join(artifact.directory, LOCK_NAME)
        File.open(lock_path, "w") do |lock|
          lock.flock(File::LOCK_EX)
          FileUtils.touch(lock_path)
          next if File.exist?(artifact.file) && !again

          compile(artifact, c_code)
          delete_unused
        end
        artifact
      rescue Errno::EACCES, Errno::EROFS, Errno::EPERM
        return artifact if File.exist?(artifact.file) && !again
        raise if @cache_dir == RLSL.temporary_cache_dir

        @cache_dir = RLSL.temporary_cache_dir
        retry
      end

      def extension_name_for(c_code)
        code_hash = Digest::SHA256.hexdigest([*build_identity, c_code].join("\0"))[0, 16]
        "#{@shader_name}_#{code_hash}"
      end

      private

      # A bundle links against one libruby, so another Ruby must not reuse it.
      def build_identity
        [@ruby_bin, RUBY_ENGINE, RUBY_VERSION, RUBY_PLATFORM, extconf_source("")]
      end

      def artifact_for(c_code, ext_name: extension_name_for(c_code))
        validated_ext_name = RLSL.validate_identifier!(ext_name, context: "extension name")
        directory = File.join(@cache_dir, extension_name_for(c_code))

        Artifact.new(
          ext_name: validated_ext_name,
          directory: directory,
          file: File.join(directory, "#{validated_ext_name}.#{@dylib_ext}")
        )
      end

      def compile(artifact, c_code)
        # An interrupted compilation leaves files that make takes for finished ones.
        FileUtils.rm_rf((Dir.children(artifact.directory) - [LOCK_NAME]).map { |name| File.join(artifact.directory, name) })
        File.write(File.join(artifact.directory, "#{artifact.ext_name}.c"), c_code)
        File.write(File.join(artifact.directory, "extconf.rb"), extconf_source(artifact.ext_name))

        run_command!(@ruby_bin, "extconf.rb", chdir: artifact.directory)
        run_command!(*@make_command, chdir: artifact.directory)
      end

      # Every change to a shader leaves the version before it in the cache. The lock tells when a shader was used last.
      def delete_unused
        Dir.glob(File.join("*", LOCK_NAME), base: @cache_dir).each do |lock|
          path = File.join(@cache_dir, lock)
          FileUtils.rm_rf(File.dirname(path)) if File.mtime(path) < Time.now - UNUSED_SECONDS
        rescue SystemCallError
          next # Another process deleted it.
        end
      end

      def declared_extension_name(c_code)
        c_code[/\bvoid\s+Init_([A-Za-z_][A-Za-z0-9_]*)\s*\(/, 1]
      end

      def extconf_source(ext_name)
        <<~RUBY
          require "mkmf"
          $CFLAGS << " -O3 -fwrapv#{@fast_math ? ' -ffast-math' : ''}"
          if RUBY_PLATFORM =~ /darwin/
            $CFLAGS << " -fblocks"
          end
          create_makefile("#{ext_name}")
        RUBY
      end

      def run_command!(*args, chdir:)
        runner = lambda do
          stdout, stderr, status = Open3.capture3(*args, chdir: chdir)
          return if status.success?

          compiler = Shellwords.split(RbConfig::CONFIG["CC"]).first
          raise Errno::ENOENT, compiler if system(compiler, "--version", out: File::NULL, err: File::NULL).nil?

          output = [stdout, stderr].reject(&:empty?).join("\n")
          raise RLSL::CompilationError, "#{args.first} failed for #{@shader_name}:\n#{output}"
        rescue Errno::ENOENT
          raise RLSL::CompilationError, "compiling shaders needs make and a C compiler, as gems with C code do; install them with `xcode-select --install` on macOS, or `apt install build-essential` on Debian and Ubuntu"
        end

        if defined?(Bundler) && Bundler.respond_to?(:with_unbundled_env)
          Bundler.with_unbundled_env { runner.call }
        else
          runner.call
        end
      end
    end
  end
end
