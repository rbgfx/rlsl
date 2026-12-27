# frozen_string_literal: true

module RLSL
  module Prism
    module Builtins
      module FunctionRegistry
        ALL_TARGETS = %i[c glsl wgsl msl].freeze
        META_TYPES = %i[any matrix scalar same first common floating].freeze

        # :componentwise functions apply to a scalar, or to each component of
        # vectors of one size. The array lists the arguments that may be scalars
        # next to a vector, which are the overloads GLSL provides.
        # :scalar_overload marks functions that every target declares with those
        # scalars, so they need no widening.
        FUNCTIONS = {
          vec2: { args: %i[any any], returns: :vec2, variadic: true, min_args: 1 },
          vec3: { args: %i[any any any], returns: :vec3, variadic: true, min_args: 1 },
          vec4: { args: %i[any any any any], returns: :vec4, variadic: true, min_args: 1 },

          mat2: { args: %i[any any any any], returns: :mat2, variadic: true, min_args: 1 },
          mat3: { args: %i[any any any any any any any any any], returns: :mat3, variadic: true, min_args: 1 },
          mat4: { args: %i[any any any any any any any any any any any any any any any any], returns: :mat4, variadic: true, min_args: 1 },

          int: { args: [:scalar], returns: :int },
          float: { args: [:scalar], returns: :float },

          sin: { args: [:float], returns: :floating, componentwise: [] },
          cos: { args: [:float], returns: :floating, componentwise: [] },
          tan: { args: [:float], returns: :floating, componentwise: [] },
          asin: { args: [:float], returns: :floating, componentwise: [] },
          acos: { args: [:float], returns: :floating, componentwise: [] },
          atan: { args: %i[float float], returns: :floating, variadic: true, min_args: 1, componentwise: [] },
          atan2: { args: %i[float float], returns: :floating, componentwise: [] },

          sinh: { args: [:float], returns: :floating, componentwise: [] },
          cosh: { args: [:float], returns: :floating, componentwise: [] },
          tanh: { args: [:float], returns: :floating, componentwise: [] },
          radians: { args: [:float], returns: :floating, componentwise: [] },
          degrees: { args: [:float], returns: :floating, componentwise: [] },

          pow: { args: %i[float float], returns: :floating, componentwise: [] },
          exp: { args: [:float], returns: :floating, componentwise: [] },
          log: { args: [:float], returns: :floating, componentwise: [] },
          exp2: { args: [:float], returns: :floating, componentwise: [] },
          log2: { args: [:float], returns: :floating, componentwise: [] },
          sqrt: { args: [:float], returns: :floating, componentwise: [] },
          inversesqrt: { args: [:float], returns: :floating, componentwise: [] },

          abs: { args: [:float], returns: :common, componentwise: [] },
          sign: { args: [:float], returns: :common, componentwise: [] },
          floor: { args: [:float], returns: :floating, componentwise: [] },
          ceil: { args: [:float], returns: :floating, componentwise: [] },
          round: { args: [:float], returns: :floating, componentwise: [] },
          trunc: { args: [:float], returns: :floating, componentwise: [] },
          fract: { args: [:float], returns: :floating, componentwise: [] },
          mod: { args: %i[float float], returns: :floating, componentwise: [1] },
          min: { args: %i[float float], returns: :common, componentwise: [1] },
          max: { args: %i[float float], returns: :common, componentwise: [1] },
          clamp: { args: %i[float float float], returns: :common, componentwise: [1, 2] },
          saturate: { args: [:float], returns: :floating, componentwise: [] },
          mix: { args: %i[float float float], returns: :floating, componentwise: [2], scalar_overload: true },
          step: { args: %i[float float], returns: :floating, componentwise: [0] },
          smoothstep: { args: %i[float float float], returns: :floating, componentwise: [0, 1] },

          length: { args: [:any], returns: :float },
          distance: { args: %i[any any], returns: :float },
          dot: { args: %i[any any], returns: :float },
          cross: { args: %i[vec3 vec3], returns: :vec3 },
          normalize: { args: [:any], returns: :same },
          reflect: { args: %i[any any], returns: :first },
          refract: { args: %i[any any float], returns: :first },

          # Many shaders declare a noise, fbm, voronoi, or hsv function of their own.
          noise: { args: [%i[float vec2 vec3]], returns: :float, replaceable: true },
          fbm: { args: [%i[vec2 vec3], :int], returns: :float, replaceable: true },
          voronoi: { args: [%i[vec2 vec3]], returns: :vec3, replaceable: true },
          hsv: { args: %i[float float float], returns: :vec3, replaceable: true },

          hash21: { args: [:vec2], returns: :float, targets: [:c] },
          hash22: { args: [:vec2], returns: :vec2, targets: [:c] },

          lessThan: { args: %i[any any], returns: :bool, targets: [] },
          lessThanEqual: { args: %i[any any], returns: :bool, targets: [] },
          greaterThan: { args: %i[any any], returns: :bool, targets: [] },
          greaterThanEqual: { args: %i[any any], returns: :bool, targets: [] },
          equal: { args: %i[any any], returns: :bool, targets: [] },
          notEqual: { args: %i[any any], returns: :bool, targets: [] },

          inverse: { args: [:matrix], returns: :same },
          transpose: { args: [:matrix], returns: :same },
          determinant: { args: [:matrix], returns: :float },

          texture2D: { args: %i[sampler2D vec2], returns: :vec4 },
          texture: { args: %i[sampler2D vec2], returns: :vec4 },
          textureLod: { args: %i[sampler2D vec2 float], returns: :vec4 },
          textureSize: { args: [:sampler2D], returns: :vec2 }
        }.freeze

        module_function

        def function?(name)
          FUNCTIONS.key?(name.to_sym)
        end

        def function_signature(name)
          FUNCTIONS[name.to_sym]
        end

        def componentwise?(name)
          !!function_signature(name)&.key?(:componentwise)
        end

        def supported_on_target?(name, target)
          signature = function_signature(name)
          return false unless signature

          Array(signature[:targets] || ALL_TARGETS).include?(target.to_sym)
        end

        def explicit_types(name)
          signature = function_signature(name)
          return [] unless signature

          ([signature[:returns]] + Array(signature[:args])).filter_map do |type|
            type if explicit_type?(type)
          end.uniq
        end

        def resolve_return_type(rule, arg_types)
          case rule
          when :same then arg_types.first
          when :first then arg_types.first
          when :common
            type = OperatorRules.common_type(arg_types)
            type if numeric_type?(type)
          when :floating
            type = arg_types.first
            return :float if type == :int

            type if type == :float || OperatorRules.vector_type?(type)
          when Symbol then rule
          end
        end

        # Returns the type each argument has to have, given the actual types.
        def componentwise_arg_types(signature, arg_types)
          vector = arg_types.find { |type| OperatorRules.vector_type?(type) }
          scalars = signature[:componentwise]
          scalars = [] unless scalars.all? { |index| OperatorRules.scalar_type?(arg_types[index]) }

          Array.new(arg_types.length) { |index| scalars.include?(index) ? :float : vector || :float }
        end

        def explicit_type?(type)
          type.is_a?(Symbol) && !META_TYPES.include?(type)
        end

        def numeric_type?(type)
          OperatorRules.scalar_type?(type) || OperatorRules.vector_type?(type)
        end
      end
    end
  end
end
