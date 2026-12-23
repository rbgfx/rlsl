# frozen_string_literal: true

module RLSL
  class BaseTranslator
    # WGSL and MSL have no matrix inverse. The bodies use GLSL type names and
    # `let`, which the block and the :declaration argument translate.
    module MatrixInverse
      BODIES = {
        mat2: <<~SHADER,
          return mat2(m[1].y, -m[0].y, -m[1].x, m[0].x) * (1.0 / determinant(m));
        SHADER
        mat3: <<~SHADER,
          return transpose(mat3(cross(m[1], m[2]), cross(m[2], m[0]), cross(m[0], m[1]))) * (1.0 / determinant(m));
        SHADER
        mat4: <<~SHADER
          let s = cross(m[0].xyz, m[1].xyz);
          let t = cross(m[2].xyz, m[3].xyz);
          let u = m[0].xyz * m[1].w - m[1].xyz * m[0].w;
          let v = m[2].xyz * m[3].w - m[3].xyz * m[2].w;
          let row0 = vec4(cross(m[1].xyz, v) + t * m[1].w, -dot(m[1].xyz, t));
          let row1 = vec4(cross(v, m[0].xyz) - t * m[0].w, dot(m[0].xyz, t));
          let row2 = vec4(cross(m[3].xyz, u) + s * m[3].w, -dot(m[3].xyz, s));
          let row3 = vec4(cross(u, m[2].xyz) - s * m[2].w, dot(m[2].xyz, s));
          return transpose(mat4(row0, row1, row2, row3)) * (1.0 / (dot(s, v) + dot(t, u)));
        SHADER
      }.freeze

      def self.definitions(target, declaration:)
        BODIES.to_h do |type, body|
          name = "rlsl_inverse_#{type}"
          translated = body.gsub(/\b(?:mat|vec)\d\b/) { |word| UniformTypes.target_type(word.to_sym, target) }
                           .gsub(/\blet\b/, declaration)
          matrix = UniformTypes.target_type(type, target)
          [name, "#{yield(name, matrix)} {\n#{translated.gsub(/^/, '    ')}}\n"]
        end
      end
    end
  end
end
