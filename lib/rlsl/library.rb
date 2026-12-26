# frozen_string_literal: true

module RLSL
  # The functions behind the built-in noise and hsv. They are written in RLSL, so every target computes the same values.
  module Library
    NOISE = {
      rlsl_noise_cell: { returns: :float, params: { x: :int, y: :int, z: :int } },
      rlsl_noise_vec2: { returns: :float, params: { p: :vec2 } },
      rlsl_noise_vec3: { returns: :float, params: { p: :vec3 } }
    }.freeze

    NOISE_SOURCE = <<~RUBY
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

    HSV = { rlsl_hsv: { returns: :vec3, params: { h: :float, s: :float, v: :float } } }.freeze

    HSV_SOURCE = <<~RUBY
      def rlsl_hsv(h, s, v)
        v * mix(vec3(1.0), clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0), s)
      end
    RUBY

    # The name in a shader that needs the functions.
    PARTS = { "rlsl_noise_vec" => [NOISE, NOISE_SOURCE], "rlsl_hsv" => [HSV, HSV_SOURCE] }.freeze

    @code = {}

    module_function

    # Returns nothing for shaders that use none of them.
    def code_for(target, *sources)
      PARTS.filter_map do |name, (functions, code)|
        next if sources.none? { |source| source.include?(name) }

        @code[[target, name]] ||= Prism::Transpiler.new({}, functions).transpile_helpers_source(code, target, functions)
      end.join("\n")
    end
  end
end
