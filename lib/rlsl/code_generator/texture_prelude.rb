# frozen_string_literal: true

module RLSL
  class CodeGenerator
    # Samples as the GPU targets do: linear filtering, coordinates clamped to
    # the edge, and the first row of the image at v = 0. Images have no mipmaps,
    # so every level of detail reads the same texels.
    module TexturePrelude
      module_function

      def code
        <<~C
          static inline vec4 rlsl_texel(sampler2D image, int x, int y) {
            x = rlsl_min_int(rlsl_max_int(x, 0), image.width - 1);
            y = rlsl_min_int(rlsl_max_int(y, 0), image.height - 1);
            const uint8_t *texel = (const uint8_t *)image.data + ((size_t)y * (size_t)image.width + (size_t)x) * 4;
            return vec4_new(texel[0] / 255.0f, texel[1] / 255.0f, texel[2] / 255.0f, texel[3] / 255.0f);
          }
          static inline vec4 rlsl_texture(sampler2D image, vec2 uv) {
            float x = fminf(fmaxf(uv.x, 0.0f), 1.0f) * (float)image.width - 0.5f;
            float y = fminf(fmaxf(uv.y, 0.0f), 1.0f) * (float)image.height - 0.5f;
            int column = (int)floorf(x), row = (int)floorf(y);
            return mix_v4(mix_v4(rlsl_texel(image, column, row), rlsl_texel(image, column + 1, row), x - (float)column),
                          mix_v4(rlsl_texel(image, column, row + 1), rlsl_texel(image, column + 1, row + 1), x - (float)column),
                          y - (float)row);
          }
          static inline vec2 rlsl_texture_size(sampler2D image) { return vec2_new((float)image.width, (float)image.height); }
          static inline vec4 rlsl_texture_lod(sampler2D image, vec2 uv, float lod) { (void)lod; return rlsl_texture(image, uv); }
        C
      end
    end
  end
end
