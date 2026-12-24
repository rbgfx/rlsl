# frozen_string_literal: true

module RLSL
  # The functions behind the built-in noise. They are written in RLSL, so every target computes the same values.
  module Noise
    FUNCTIONS = {
      rlsl_noise_cell: { returns: :float, params: { x: :int, y: :int, z: :int } },
      rlsl_noise_vec2: { returns: :float, params: { p: :vec2 } },
      rlsl_noise_vec3: { returns: :float, params: { p: :vec3 } }
    }.freeze

    SOURCE = <<~RUBY
      def rlsl_noise_cell(x, y, z)
        n = x * 374761393 + y * 668265263 + z * 1440662683
        n = (n ^ ((n >> 15) & 0x1ffff)) * 739982445
        n = (n ^ ((n >> 12) & 0xfffff)) * 695872825
        float((n ^ ((n >> 15) & 0x1ffff)) & 0xffffff) / 16777215.0
      end

      def rlsl_noise_vec2(p)
        cell = floor(p)
        x = int(cell.x)
        y = int(cell.y)
        f = p - cell
        f = f * f * (3.0 - 2.0 * f)
        mix(
          mix(rlsl_noise_cell(x, y, 0), rlsl_noise_cell(x + 1, y, 0), f.x),
          mix(rlsl_noise_cell(x, y + 1, 0), rlsl_noise_cell(x + 1, y + 1, 0), f.x),
          f.y
        )
      end

      def rlsl_noise_vec3(p)
        cell = floor(p)
        x = int(cell.x)
        y = int(cell.y)
        z = int(cell.z)
        f = p - cell
        f = f * f * (3.0 - 2.0 * f)
        near = mix(
          mix(rlsl_noise_cell(x, y, z), rlsl_noise_cell(x + 1, y, z), f.x),
          mix(rlsl_noise_cell(x, y + 1, z), rlsl_noise_cell(x + 1, y + 1, z), f.x),
          f.y
        )
        far = mix(
          mix(rlsl_noise_cell(x, y, z + 1), rlsl_noise_cell(x + 1, y, z + 1), f.x),
          mix(rlsl_noise_cell(x, y + 1, z + 1), rlsl_noise_cell(x + 1, y + 1, z + 1), f.x),
          f.y
        )
        mix(near, far, f.z)
      end
    RUBY

    @code = {}

    module_function

    # Returns nothing for shaders without noise.
    def code_for(target, *sources)
      return "" if sources.none? { |source| source.include?("rlsl_noise_vec") }

      @code[target] ||= Prism::Transpiler.new({}, FUNCTIONS).transpile_helpers_source(SOURCE, target, FUNCTIONS)
    end
  end
end
