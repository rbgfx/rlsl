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
            const uint8_t *texel = (const uint8_t *)image.data + ((size_t)y * (size_t)image.width + (size_t)x) * 4;
            return vec4_new(texel[0] / 255.0f, texel[1] / 255.0f, texel[2] / 255.0f, texel[3] / 255.0f);
          }
          static inline vec4 rlsl_texture(sampler2D image, vec2 uv) {
            float x = fminf(fmaxf(uv.x, 0.0f), 1.0f) * (float)image.width - 0.5f;
            float y = fminf(fmaxf(uv.y, 0.0f), 1.0f) * (float)image.height - 0.5f;
            int column = (int)floorf(x), row = (int)floorf(y);
            int left = rlsl_max_int(column, 0), right = rlsl_min_int(column + 1, image.width - 1);
            int top = rlsl_max_int(row, 0), bottom = rlsl_min_int(row + 1, image.height - 1);
            return mix_v4(mix_v4(rlsl_texel(image, left, top), rlsl_texel(image, right, top), x - (float)column),
                          mix_v4(rlsl_texel(image, left, bottom), rlsl_texel(image, right, bottom), x - (float)column),
                          y - (float)row);
          }
          static inline vec4 rlsl_texture_lod(sampler2D image, vec2 uv, float lod) { (void)lod; return rlsl_texture(image, uv); }
        C
      end
    end
  end
end
