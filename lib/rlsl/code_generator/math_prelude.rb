# frozen_string_literal: true

module RLSL
  class CodeGenerator
    module MathPrelude
      VECTOR_COMPONENTS = { vec2: %w[x y], vec3: %w[x y z], vec4: %w[x y z w] }.freeze

      module_function

      def componentwise_functions
        @componentwise_functions ||= generate_componentwise_functions
      end

      def generate_componentwise_functions
        scalar_functions = Prism::Emitters::CEmitter::PROFILE.math_functions.merge(mod: "rlsl_mod")
        Prism::Builtins::FUNCTIONS.select { |name, _signature| Prism::Builtins.componentwise?(name) }.flat_map do |name, signature|
          parameters = %w[a b c].first(name == :atan ? 1 : signature[:args].length)
          VECTOR_COMPONENTS.map do |type, components|
            values = components.map do |component|
              "#{scalar_functions.fetch(name)}(#{parameters.map { |parameter| "#{parameter}.#{component}" }.join(', ')})"
            end
            "static inline #{type} rlsl_#{name}_#{type}(#{parameters.map { |parameter| "#{type} #{parameter}" }.join(', ')}) " \
              "{ return (#{type}){#{values.join(', ')}}; }"
          end
        end.join("\n")
      end

      def equality_functions
        VECTOR_COMPONENTS.map do |type, components|
          comparison = components.map { |component| "a.#{component} == b.#{component}" }.join(" && ")
          "static inline int rlsl_equal_#{type}(#{type} a, #{type} b) { return #{comparison}; }"
        end.join("\n")
      end

      def reflection_functions
        VECTOR_COMPONENTS.map do |type, components|
          reflected = components.map { |component| "i.#{component} - 2.0f * d * n.#{component}" }.join(", ")
          refracted = components.map { |component| "eta * i.#{component} - s * n.#{component}" }.join(", ")
          <<~C
            static inline #{type} rlsl_reflect_#{type}(#{type} i, #{type} n) {
              float d = #{type}_dot(n, i);
              return (#{type}){#{reflected}};
            }
            static inline #{type} rlsl_refract_#{type}(#{type} i, #{type} n, float eta) {
              float d = #{type}_dot(n, i);
              float k = 1.0f - eta * eta * (1.0f - d * d);
              if (k < 0.0f) return #{type}_splat(0.0f);
              float s = eta * d + sqrtf(k);
              return (#{type}){#{refracted}};
            }
          C
        end.join
      end

      def code
        <<~C
          static inline vec2 vec2_new(float x, float y) { return (vec2){x, y}; }
          static inline vec3 vec3_new(float x, float y, float z) { return (vec3){x, y, z}; }
          static inline vec4 vec4_new(float x, float y, float z, float w) { return (vec4){x, y, z, w}; }
          static inline vec2 vec2_splat(float x) { return vec2_new(x, x); }
          static inline vec3 vec3_splat(float x) { return vec3_new(x, x, x); }
          static inline vec4 vec4_splat(float x) { return vec4_new(x, x, x, x); }

          static inline vec2 vec2_from_vec2(vec2 v) { return v; }
          static inline vec3 vec3_from_vec3(vec3 v) { return v; }
          static inline vec4 vec4_from_vec4(vec4 v) { return v; }
          static inline vec3 vec3_from_vec2_float(vec2 v, float z) { return vec3_new(v.x, v.y, z); }
          static inline vec3 vec3_from_float_vec2(float x, vec2 v) { return vec3_new(x, v.x, v.y); }
          static inline vec4 vec4_from_vec3_float(vec3 v, float w) { return vec4_new(v.x, v.y, v.z, w); }
          static inline vec4 vec4_from_float_vec3(float x, vec3 v) { return vec4_new(x, v.x, v.y, v.z); }
          static inline vec4 vec4_from_vec2_vec2(vec2 a, vec2 b) { return vec4_new(a.x, a.y, b.x, b.y); }
          static inline vec4 vec4_from_vec2_float_float(vec2 v, float z, float w) { return vec4_new(v.x, v.y, z, w); }
          static inline vec4 vec4_from_float_vec2_float(float x, vec2 v, float w) { return vec4_new(x, v.x, v.y, w); }
          static inline vec4 vec4_from_float_float_vec2(float x, float y, vec2 v) { return vec4_new(x, y, v.x, v.y); }

          static inline float vec2_component(vec2 v, int i) { return i == 0 ? v.x : v.y; }
          static inline float vec3_component(vec3 v, int i) { return i == 0 ? v.x : (i == 1 ? v.y : v.z); }
          static inline float vec4_component(vec4 v, int i) {
            return i == 0 ? v.x : (i == 1 ? v.y : (i == 2 ? v.z : v.w));
          }

          static inline float *rlsl_reference_vec2(vec2 *v, int i) { return i == 0 ? &v->x : &v->y; }
          static inline float *rlsl_reference_vec3(vec3 *v, int i) { return i == 0 ? &v->x : (i == 1 ? &v->y : &v->z); }
          static inline float *rlsl_reference_vec4(vec4 *v, int i) {
            return i == 0 ? &v->x : (i == 1 ? &v->y : (i == 2 ? &v->z : &v->w));
          }

          #define RLSL_DEFINE_SWIZZLES(type) \
            static inline vec2 type##_swizzle2(type v, int a, int b) { \
              return vec2_new(type##_component(v, a), type##_component(v, b)); \
            } \
            static inline vec3 type##_swizzle3(type v, int a, int b, int c) { \
              return vec3_new(type##_component(v, a), type##_component(v, b), type##_component(v, c)); \
            } \
            static inline vec4 type##_swizzle4(type v, int a, int b, int c, int d) { \
              return vec4_new(type##_component(v, a), type##_component(v, b), type##_component(v, c), type##_component(v, d)); \
            }
          RLSL_DEFINE_SWIZZLES(vec2)
          RLSL_DEFINE_SWIZZLES(vec3)
          RLSL_DEFINE_SWIZZLES(vec4)
          #undef RLSL_DEFINE_SWIZZLES

          static inline vec2 vec2_add(vec2 a, vec2 b) { return (vec2){a.x + b.x, a.y + b.y}; }
          static inline vec3 vec3_add(vec3 a, vec3 b) { return (vec3){a.x + b.x, a.y + b.y, a.z + b.z}; }
          static inline vec4 vec4_add(vec4 a, vec4 b) { return (vec4){a.x + b.x, a.y + b.y, a.z + b.z, a.w + b.w}; }

          static inline vec2 vec2_sub(vec2 a, vec2 b) { return (vec2){a.x - b.x, a.y - b.y}; }
          static inline vec3 vec3_sub(vec3 a, vec3 b) { return (vec3){a.x - b.x, a.y - b.y, a.z - b.z}; }
          static inline vec4 vec4_sub(vec4 a, vec4 b) { return (vec4){a.x - b.x, a.y - b.y, a.z - b.z, a.w - b.w}; }

          static inline vec2 vec2_add_scalar(vec2 a, float s) { return (vec2){a.x + s, a.y + s}; }
          static inline vec3 vec3_add_scalar(vec3 a, float s) { return (vec3){a.x + s, a.y + s, a.z + s}; }
          static inline vec4 vec4_add_scalar(vec4 a, float s) { return (vec4){a.x + s, a.y + s, a.z + s, a.w + s}; }
          static inline vec2 vec2_scalar_add(float s, vec2 a) { return vec2_add_scalar(a, s); }
          static inline vec3 vec3_scalar_add(float s, vec3 a) { return vec3_add_scalar(a, s); }
          static inline vec4 vec4_scalar_add(float s, vec4 a) { return vec4_add_scalar(a, s); }

          static inline vec2 vec2_sub_scalar(vec2 a, float s) { return (vec2){a.x - s, a.y - s}; }
          static inline vec3 vec3_sub_scalar(vec3 a, float s) { return (vec3){a.x - s, a.y - s, a.z - s}; }
          static inline vec4 vec4_sub_scalar(vec4 a, float s) { return (vec4){a.x - s, a.y - s, a.z - s, a.w - s}; }
          static inline vec2 vec2_scalar_sub(float s, vec2 a) { return (vec2){s - a.x, s - a.y}; }
          static inline vec3 vec3_scalar_sub(float s, vec3 a) { return (vec3){s - a.x, s - a.y, s - a.z}; }
          static inline vec4 vec4_scalar_sub(float s, vec4 a) { return (vec4){s - a.x, s - a.y, s - a.z, s - a.w}; }

          static inline vec2 vec2_mul_scalar(vec2 a, float s) { return (vec2){a.x * s, a.y * s}; }
          static inline vec3 vec3_mul_scalar(vec3 a, float s) { return (vec3){a.x * s, a.y * s, a.z * s}; }
          static inline vec4 vec4_mul_scalar(vec4 a, float s) { return (vec4){a.x * s, a.y * s, a.z * s, a.w * s}; }
          static inline vec2 vec2_scalar_mul(float s, vec2 a) { return vec2_mul_scalar(a, s); }
          static inline vec3 vec3_scalar_mul(float s, vec3 a) { return vec3_mul_scalar(a, s); }
          static inline vec4 vec4_scalar_mul(float s, vec4 a) { return vec4_mul_scalar(a, s); }
          static inline vec2 vec2_mul_components(vec2 a, vec2 b) { return (vec2){a.x * b.x, a.y * b.y}; }
          static inline vec3 vec3_mul_components(vec3 a, vec3 b) { return (vec3){a.x * b.x, a.y * b.y, a.z * b.z}; }
          static inline vec4 vec4_mul_components(vec4 a, vec4 b) { return (vec4){a.x * b.x, a.y * b.y, a.z * b.z, a.w * b.w}; }

          static inline vec2 vec2_div_scalar(vec2 a, float s) { return (vec2){a.x / s, a.y / s}; }
          static inline vec3 vec3_div_scalar(vec3 a, float s) { return (vec3){a.x / s, a.y / s, a.z / s}; }
          static inline vec4 vec4_div_scalar(vec4 a, float s) { return (vec4){a.x / s, a.y / s, a.z / s, a.w / s}; }
          static inline vec2 vec2_scalar_div(float s, vec2 a) { return (vec2){s / a.x, s / a.y}; }
          static inline vec3 vec3_scalar_div(float s, vec3 a) { return (vec3){s / a.x, s / a.y, s / a.z}; }
          static inline vec4 vec4_scalar_div(float s, vec4 a) { return (vec4){s / a.x, s / a.y, s / a.z, s / a.w}; }
          static inline vec2 vec2_div_components(vec2 a, vec2 b) { return (vec2){a.x / b.x, a.y / b.y}; }
          static inline vec3 vec3_div_components(vec3 a, vec3 b) { return (vec3){a.x / b.x, a.y / b.y, a.z / b.z}; }
          static inline vec4 vec4_div_components(vec4 a, vec4 b) { return (vec4){a.x / b.x, a.y / b.y, a.z / b.z, a.w / b.w}; }

          /* Legacy names used by raw C fragments. */
          static inline vec2 vec2_mul(vec2 a, float s) { return vec2_mul_scalar(a, s); }
          static inline vec3 vec3_mul(vec3 a, float s) { return vec3_mul_scalar(a, s); }
          static inline vec2 vec2_div(vec2 a, float s) { return vec2_div_scalar(a, s); }
          static inline vec3 vec3_div(vec3 a, float s) { return vec3_div_scalar(a, s); }

          static inline float vec2_dot(vec2 a, vec2 b) { return a.x * b.x + a.y * b.y; }
          static inline float vec3_dot(vec3 a, vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
          static inline float vec4_dot(vec4 a, vec4 b) { return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w; }

          static inline vec3 vec3_cross(vec3 a, vec3 b) {
            return vec3_new(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
          }

          static inline float vec2_length(vec2 v) { return sqrtf(v.x * v.x + v.y * v.y); }
          static inline float vec3_length(vec3 v) { return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z); }
          static inline float vec4_length(vec4 v) { return sqrtf(vec4_dot(v, v)); }

          static inline float vec2_distance(vec2 a, vec2 b) { return vec2_length(vec2_sub(a, b)); }
          static inline float vec3_distance(vec3 a, vec3 b) { return vec3_length(vec3_sub(a, b)); }
          static inline float vec4_distance(vec4 a, vec4 b) { return vec4_length(vec4_sub(a, b)); }

          static inline vec2 vec2_normalize(vec2 v) { float l = vec2_length(v); return l > 0 ? vec2_div_scalar(v, l) : v; }
          static inline vec3 vec3_normalize(vec3 v) { float l = vec3_length(v); return l > 0 ? vec3_div_scalar(v, l) : v; }
          static inline vec4 vec4_normalize(vec4 v) { float l = vec4_length(v); return l > 0 ? vec4_div_scalar(v, l) : v; }

          static inline float fract(float x) { return x - floorf(x); }
          static inline float rlsl_mod(float x, float y) { return x - y * floorf(x / y); }
          static inline float sign_f(float x) { return (x > 0.0f) - (x < 0.0f); }
          static inline float step_f(float edge, float x) { return x < edge ? 0.0f : 1.0f; }
          static inline float rlsl_radians(float x) { return x * (PI / 180.0f); }
          static inline float rlsl_degrees(float x) { return x * (180.0f / PI); }
          static inline float rlsl_inversesqrt(float x) { return 1.0f / sqrtf(x); }
          static inline float mix_f(float a, float b, float t) { return a + (b - a) * t; }
          static inline vec2 mix_v2(vec2 a, vec2 b, float t) {
            return (vec2){a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t};
          }
          static inline vec3 mix_v3(vec3 a, vec3 b, float t) {
            return (vec3){a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t};
          }
          static inline vec4 mix_v4(vec4 a, vec4 b, float t) {
            return (vec4){a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.z + (b.z - a.z) * t, a.w + (b.w - a.w) * t};
          }

          static inline float clamp_f(float x, float lo, float hi) {
            return x < lo ? lo : (x > hi ? hi : x);
          }
          static inline float rlsl_saturate(float x) { return clamp_f(x, 0.0f, 1.0f); }

          static inline float smoothstep(float edge0, float edge1, float x) {
            float t = clamp_f((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
            return t * t * (3.0f - 2.0f * t);
          }

          static inline int rlsl_sign_int(int x) { return (x > 0) - (x < 0); }
          static inline int rlsl_min_int(int a, int b) { return b < a ? b : a; }
          static inline int rlsl_max_int(int a, int b) { return a < b ? b : a; }
          static inline int rlsl_clamp_int(int x, int lo, int hi) { return x < lo ? lo : (x > hi ? hi : x); }

          #{componentwise_functions}
          #{equality_functions}

          static inline float hash21(vec2 p) {
            float dot = p.x * 12.9898f + p.y * 78.233f;
            return fract(sinf(dot) * 43758.5453f);
          }

          static inline vec2 hash22(vec2 p) {
            float x = sinf(vec2_dot(p, vec2_new(127.1f, 311.7f)));
            float y = sinf(vec2_dot(p, vec2_new(269.5f, 183.3f)));
            return vec2_new(fract(x * 43758.5453f), fract(y * 43758.5453f));
          }

          #{reflection_functions}

          /* Names used by raw C fragments. */
          static inline vec3 reflect(vec3 I, vec3 N) { return rlsl_reflect_vec3(I, N); }
          static inline vec3 refract(vec3 I, vec3 N, float eta) { return rlsl_refract_vec3(I, N, eta); }
        C
      end
    end
  end
end
