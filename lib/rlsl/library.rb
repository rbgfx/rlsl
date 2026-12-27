# frozen_string_literal: true

module RLSL
  # The functions behind the built-in noise, fbm, voronoi, and hsv. They are written in RLSL, so every target computes the same values.
  module Library
    CELL = { rlsl_noise_cell: { returns: :float, params: { x: :int, y: :int, z: :int } } }.freeze

    CELL_SOURCE = <<~RUBY
      def rlsl_noise_cell(x, y, z)
        n = x * 374761393 + y * 668265263 + z * 1440662683
        n = (n ^ ((n >> 15) & 0x1ffff)) * 739982445
        n = (n ^ ((n >> 12) & 0xfffff)) * 695872825
        float((n ^ ((n >> 15) & 0x1ffff)) & 0xffffff) / 16777215.0
      end
    RUBY

    NOISE = {
      rlsl_noise_vec2: { returns: :float, params: { p: :vec2 } },
      rlsl_noise_vec3: { returns: :float, params: { p: :vec3 } }
    }.freeze

    NOISE_SOURCE = <<~RUBY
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

    FBM = {
      rlsl_fbm_vec2: { returns: :float, params: { p: :vec2, octaves: :int } },
      rlsl_fbm_vec3: { returns: :float, params: { p: :vec3, octaves: :int } }
    }.freeze

    # Turning the position between the layers hides the grid of the noise.
    FBM_SOURCE = <<~RUBY
      def rlsl_fbm_vec2(p, octaves)
        sum = 0.0
        total = 0.0
        strength = 0.5
        octaves.times do |i|
          sum += strength * rlsl_noise_vec2(p)
          total += strength
          strength *= 0.5
          p = vec2(1.6 * p.x + 1.2 * p.y, 1.6 * p.y - 1.2 * p.x) + 17.0
        end
        sum / max(total, 0.5)
      end

      def rlsl_fbm_vec3(p, octaves)
        sum = 0.0
        total = 0.0
        strength = 0.5
        octaves.times do |i|
          sum += strength * rlsl_noise_vec3(p)
          total += strength
          strength *= 0.5
          p = vec3(1.6 * p.x + 1.2 * p.y, 1.6 * p.y - 1.2 * p.x, 2.0 * p.z) + 17.0
        end
        sum / max(total, 0.5)
      end
    RUBY

    VORONOI = {
      rlsl_voronoi_vec2: { returns: :vec3, params: { p: :vec2 } },
      rlsl_voronoi_vec3: { returns: :vec3, params: { p: :vec3 } }
    }.freeze

    # Every cell has one point, which keeps a distance of 0.05 from the sides.
    # The two nearest points are then always in the cell of the position or in those next to it.
    VORONOI_SOURCE = <<~RUBY
      def rlsl_voronoi_vec2(p)
        cell = floor(p)
        f = p - cell + 0.95
        nearest = 9.0
        second = 9.0
        value = 0.0
        3.times do |i|
          3.times do |j|
            x = int(cell.x) + i - 1
            y = int(cell.y) + j - 1
            away = vec2(float(i), float(j)) + 0.9 * vec2(rlsl_noise_cell(x, y, 1000), rlsl_noise_cell(x, y, 2000)) - f
            distance = dot(away, away)
            if distance < nearest
              second = nearest
              nearest = distance
              value = rlsl_noise_cell(x, y, 4000)
            elsif distance < second
              second = distance
            end
          end
        end
        vec3(sqrt(nearest), sqrt(second), value)
      end

      def rlsl_voronoi_vec3(p)
        cell = floor(p)
        f = p - cell + 0.95
        nearest = 9.0
        second = 9.0
        value = 0.0
        3.times do |i|
          3.times do |j|
            3.times do |k|
              x = int(cell.x) + i - 1
              y = int(cell.y) + j - 1
              z = int(cell.z) + k - 1
              place = vec3(rlsl_noise_cell(x, y, z + 1000), rlsl_noise_cell(x, y, z + 2000), rlsl_noise_cell(x, y, z + 3000))
              away = vec3(float(i), float(j), float(k)) + 0.9 * place - f
              distance = dot(away, away)
              if distance < nearest
                second = nearest
                nearest = distance
                value = rlsl_noise_cell(x, y, z + 4000)
              elsif distance < second
                second = distance
              end
            end
          end
        end
        vec3(sqrt(nearest), sqrt(second), value)
      end
    RUBY

    HSV = { rlsl_hsv: { returns: :vec3, params: { h: :float, s: :float, v: :float } } }.freeze

    HSV_SOURCE = <<~RUBY
      def rlsl_hsv(h, s, v)
        v * mix(vec3(1.0), clamp(abs(fract(h + vec3(0.0, 2.0 / 3.0, 1.0 / 3.0)) * 6.0 - 3.0) - 1.0, 0.0, 1.0), s)
      end
    RUBY

    # The names in a shader that need the functions.
    PARTS = {
      /rlsl_(?:noise|fbm|voronoi)_vec/ => [CELL, CELL_SOURCE],
      /rlsl_(?:noise|fbm)_vec/ => [NOISE, NOISE_SOURCE],
      /rlsl_fbm_vec/ => [FBM, FBM_SOURCE],
      /rlsl_voronoi_vec/ => [VORONOI, VORONOI_SOURCE],
      /rlsl_hsv/ => [HSV, HSV_SOURCE]
    }.freeze

    @code = {}

    module_function

    # Returns nothing for shaders that use none of them.
    def code_for(target, *sources)
      PARTS.filter_map do |name, (functions, code)|
        next if sources.none? { |source| source.match?(name) }

        known = CELL.merge(NOISE, functions)
        @code[[target, name]] ||= Prism::Transpiler.new({}, known).transpile_helpers_source(code, target, known)
      end.join("\n")
    end
  end
end
