# frozen_string_literal: true

require "set"

module RLSL
  # Ruby accepts variable, helper, and uniform names that a target language
  # reserves. Such names get a prefix in the generated source.
  module ReservedNames
    PREFIX = "_rlsl_"
    HELPER_PREFIX = "_rlsl_fn_"

    KEYWORDS = {
      c: %w[
        ID EOF HUGE_VAL INFINITY MAXFLOAT M_E M_PI NAN NULL PI TAU VALUE asm auto bool break case char const continue
        default do double else enum extern far float for goto if inline int linux long near register restrict return
        short signed sizeof static struct switch typedef typeof union unix unsigned void volatile while
      ],
      glsl: %w[
        active asm atomic_uint attribute bool break buffer bvec2 bvec3 bvec4 case cast centroid class coherent common
        const continue default discard dmat2 dmat3 dmat4 do double dvec2 dvec3 dvec4 else enum extern external filter
        fixed flat float for fvec2 fvec3 fvec4 goto half highp hvec2 hvec3 hvec4 if image2D in inline inout input int
        interface invariant ivec2 ivec3 ivec4 layout length long lowp main mediump namespace noinline noperspective out output
        partition patch precise precision public readonly resource restrict return sample sampler2D sampler3D
        samplerCube shared short sizeof smooth static struct subroutine superp switch template this typedef uint
        uniform union unsigned using uvec2 uvec3 uvec4 varying void volatile while writeonly
      ],
      wgsl: %w[
        _ NULL Self abstract active alias alignas alignof array as asm asm_fragment async attribute auto await become
        bool break case cast catch class co_await co_return co_yield coherent column_major common compile
        compile_fragment concept const const_assert const_cast consteval constexpr constinit continue continuing crate
        debugger decltype default delete demote demote_to_helper diagnostic discard do dynamic_cast else enable enum
        explicit export extends extern external f32 fallthrough filter final finally fn for friend from fxgroup get
        goto groupshared highp i32 if impl implements import inline instanceof interface layout let loop lowp macro
        macro_rules main match mediump meta mod module move mut mutable namespace new nil noexcept noinline
        nointerpolation non_coherent noncoherent noperspective null nullptr of operator override package packoffset
        parameter partial pass patch pixelfragment precise precision premerge priv protected pub public readonly ref
        regardless register reinterpret_cast require requires resource restrict return select self set shared sizeof
        smooth snorm static static_assert static_cast std struct subroutine super switch target template this
        thread_local throw trait try type typedef typeid typename typeof union unless unorm unsafe unsized use using
        var varying virtual volatile wgsl where while with writeonly yield
      ],
      msl: %w[
        HUGE_VALF INFINITY MAXFLOAT NAN and and_eq asm auto bfloat bitand bitor bool break case catch char class compl
        const const_cast constant constexpr continue decltype default delete device do double dynamic_cast else enum
        explicit export extern float float2 float2x2 float3 float3x3 float4 float4x4 for fragment friend goto half
        half2 half3 half4 if inline int int2 int3 int4 kernel level long main metal mutable namespace new noexcept not
        not_eq nullptr object_data operator or or_eq private protected public ray_data register reinterpret_cast return
        sampler short signed size_t sizeof static static_assert static_cast struct switch template this thread
        thread_local threadgroup throw try typedef typeid typename uchar uint ulong union unsigned ushort using vertex
        virtual void volatile while xor xor_eq
      ]
    }.transform_values { |names| names.to_set.freeze }.freeze

    # A helper with the same signature as one of these is ambiguous or rejected.
    STANDARD_FUNCTIONS = {
      glsl: %w[
        abs acos acosh all any asin asinh atan atanh ceil clamp cos cosh cross degrees determinant distance dot equal
        exp exp2 faceforward floor fma fract inverse inversesqrt isinf isnan length log log2 max min mix mod modf
        normalize not outerProduct pow radians reflect refract round roundEven sign sin sinh smoothstep sqrt step tan
        tanh texture textureLod transpose trunc
      ],
      msl: %w[
        abs absdiff acos acosh all any asin asinh atan atan2 atanh ceil clamp copysign cos cosh cospi cross determinant
        distance distance_squared divide dot exp exp10 exp2 fabs faceforward fdim floor fma fmax fmin fmod fract frexp
        ilogb isfinite isinf isnan isnormal ldexp length length_squared log log10 log2 max median3 min mix modf
        nextafter normalize pow powr reflect refract rint rlsl_mod rotate round rsqrt saturate select sign signbit sin
        sincos sinh sinpi smoothstep sqrt step tan tanh tanpi transpose trunc
      ]
    }.transform_values { |names| names.to_set.freeze }.freeze

    module_function

    def escape_helper(name, target)
      return name.to_s unless reserved?(name, target) || STANDARD_FUNCTIONS[target]&.include?(name.to_s)

      "#{HELPER_PREFIX}#{name}"
    end

    def reserved?(name, target)
      KEYWORDS.key?(target) && KEYWORDS.fetch(target).include?(name.to_s)
    end

    def escape(name, target)
      reserved?(name, target) ? "#{PREFIX}#{name}" : name.to_s
    end
  end
end
