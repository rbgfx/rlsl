# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class CEmitter < TargetEmitter
        PROFILE = TargetProfile.new(
          type_map: {
            float: "float",
            int: "int",
            bool: "int",
            vec2: "vec2",
            vec3: "vec3",
            vec4: "vec4",
            mat2: "mat2",
            mat3: "mat3",
            mat4: "mat4",
            sampler2D: "sampler2D"
          },
          vector_constructors: {
            vec2: "vec2_new",
            vec3: "vec3_new",
            vec4: "vec4_new"
          },
          matrix_constructors: {
            mat2: "rlsl_new_mat2",
            mat3: "rlsl_new_mat3",
            mat4: "rlsl_new_mat4"
          },
          texture_functions: {
            texture2D: "rlsl_texture",
            texture: "rlsl_texture",
            textureLod: "rlsl_texture_lod"
          },
          math_functions: {
            sin: "sinf",
            cos: "cosf",
            tan: "tanf",
            asin: "asinf",
            acos: "acosf",
            atan: "atanf",
            atan2: "atan2f",
            sinh: "sinhf",
            cosh: "coshf",
            tanh: "tanhf",
            radians: "rlsl_radians",
            degrees: "rlsl_degrees",
            sqrt: "sqrtf",
            inversesqrt: "rlsl_inversesqrt",
            pow: "powf",
            exp: "expf",
            log: "logf",
            exp2: "exp2f",
            log2: "log2f",
            abs: "fabsf",
            floor: "floorf",
            ceil: "ceilf",
            round: "rintf",
            trunc: "truncf",
            saturate: "rlsl_saturate",
            sign: "sign_f",
            step: "step_f",
            min: "fminf",
            max: "fmaxf",
            fract: "fract",
            clamp: "clamp_f",
            mix: "mix_f",
            smoothstep: "smoothstep",
            length: "vec_length",
            normalize: "vec_normalize",
            dot: "vec_dot"
          },
          vector_ops: {
            "+" => "add",
            "-" => "sub",
            "*" => "mul",
            "/" => "div"
          },
          int_functions: {
            abs: "abs",
            sign: "rlsl_sign_int",
            min: "rlsl_min_int",
            max: "rlsl_max_int",
            clamp: "rlsl_clamp_int"
          },
          call_resolver: :emit_profile_func_call,
          binary_op_resolver: :emit_profile_binary_op
        ).freeze

        protected

        def target
          :c
        end

        def format_number(value, type: nil)
          formatted = super(value, type: type)
          return formatted if type == :int || value.is_a?(Integer)

          "#{formatted}f"
        end

        # Headers and the prelude already declare names such as random, index,
        # and time. The macro gives the helper its own symbol, and it leaves
        # variables and uniform fields with the same name alone.
        def function_alias(name)
          "#define #{name}(...) #{ReservedNames::HELPER_PREFIX}#{name}(__VA_ARGS__)\n"
        end

        def emit_profile_func_call(node)
          name = node.name.to_sym
          return emit_c_vector_constructor(node) if vector_type?(name)
          return emit_c_matrix_constructor(node) if Builtins.matrix_type?(name)
          return "(#{name})(#{emit(node.args.first)})" if %i[int float].include?(name)
          if %i[transpose determinant inverse].include?(name)
            return emit_named_call("rlsl_#{name}_#{node.args.first.type}", node.args)
          end
          name = :atan2 if name == :atan && node.args.length == 2
          return emit_componentwise_call(name, node) if Builtins.componentwise?(name) && name != :mod
          if %i[distance cross].include?(name) && vector_type?(node.args.first&.type)
            return emit_named_call("#{node.args.first.type}_#{name}", node.args,
                                   expected_types: node.expected_arg_types)
          end
          if %i[reflect refract].include?(name)
            return emit_named_call("rlsl_#{name}_#{node.type}", node.args, expected_types: node.expected_arg_types)
          end
          if vector_math_call?(name, node)
            return emit_named_call("#{node.args.first.type}_#{name}", node.args,
                                   expected_types: node.expected_arg_types)
          end
        end

        def emit_componentwise_call(name, node)
          function = if name == :mix && vector_type?(node.type) && !vector_type?(node.args.last.type)
                       "mix_#{vector_suffix(node.type)}"
                     elsif vector_type?(node.type)
                       "rlsl_#{name}_#{node.type}"
                     elsif node.type == :int
                       profile.int_functions.fetch(name)
                     else
                       profile.math_functions.fetch(name)
                     end
          emit_named_call(function, node.args, expected_types: node.expected_arg_types)
        end

        def emit_vector_equality(node)
          call = emit_named_call("rlsl_equal_#{node.left.type}", [node.left, node.right])
          node.operator == "==" ? call : "!#{call}"
        end

        def emit_power(node)
          function = vector_type?(node.type) ? "rlsl_pow_#{node.type}" : "powf"
          emit_named_call(function, [node.left, node.right], expected_types: [node.type, node.type])
        end

        def modulo_function(type)
          vector_type?(type) ? "rlsl_mod_#{type}" : super
        end

        def widen(node, vector_type)
          "#{vector_type}_splat(#{emit_float_operand(node)})"
        end

        def emit_profile_binary_op(node)
          return unless profile.vector_ops.key?(node.operator)

          emit_matrix_binary_op(node) || emit_vector_binary_op(node)
        end

        def emit_matrix_binary_op(node)
          left, right = [node.left.type, node.right.type].map { |type| Builtins.matrix_type?(type) }
          return unless left || right

          function, operands = if left && right
                                 [profile.vector_ops.fetch(node.operator), [node.left, node.right]]
                               elsif vector_type?(node.type)
                                 [left ? "transform" : "transform_left", [node.left, node.right]]
                               else
                                 ["scale", left ? [node.left, node.right] : [node.right, node.left]]
                               end
          matrix = left ? node.left.type : node.right.type
          emit_named_call("rlsl_#{function}_#{matrix}", operands,
                          expected_types: operands.map { |operand| Builtins.scalar_type?(operand.type) ? :float : nil })
        end

        def emit_signed_bits(value)
          "(int)#{value}"
        end

        # C leaves a shift undefined when it moves bits into the sign or by more than 31 places.
        def emit_shift(value, operator, count)
          return "(#{value} >> (#{count} & 31))" if operator == ">>"

          "((int)((unsigned)#{value} << (#{count} & 31)))"
        end

        def emit_array_index(node)
          type = node.array.type
          return "#{type}_component(#{emit(node.array)}, #{emit_index(node.index)})" if vector_type?(type)
          return "rlsl_column_#{type}(#{emit(node.array)}, #{emit_index(node.index)})" if Builtins.matrix_type?(type)
          return super if node.index.is_a?(IR::Literal) || !TypeShapes.array?(type) || type.element_count.nil?

          # An index outside the array would read or write memory of the Ruby process.
          "#{emit(node.array)}[rlsl_clamp_int(#{emit_index(node.index)}, 0, #{type.element_count - 1})]"
        end

        def emit_unary_op(node)
          if node.operator == "-" && vector_type?(node.operand.type)
            return emit_named_call("#{node.operand.type}_mul_scalar", [node.operand, IR::Literal.new(-1.0, :float)])
          end

          super
        end

        def emit_assignment(node)
          return emit_swizzle_assignment(node) if swizzle_assignment?(node)
          return super unless node.target.is_a?(IR::ArrayIndex) && vector_type?(node.target.array.type)

          vector = node.target.array
          reference = "rlsl_reference_#{vector.type}(&#{emit(vector)}, #{emit_index(node.target.index)})"
          "*#{reference} = #{emit_typed_argument(node.value, :float)}"
        end

        def emit_bool_literal(node)
          node.value ? "1" : "0"
        end

        def uniform_parameters(uniforms)
          uniforms.empty? ? [] : ["const Uniforms *_rlsl_u"]
        end

        def uniform_arguments(uniforms)
          uniforms.empty? ? [] : [uniform_reference]
        end

        def emit_var_ref(node)
          return super unless node.type == :uniforms

          module_scope? ? "_rlsl_u" : "&u"
        end

        def emit_field_access(node)
          if node.receiver.type == :uniforms
            return "#{module_scope? ? '_rlsl_u->' : 'u.'}#{ReservedNames.escape(node.field, target)}"
          end

          field = node.field.to_s
          if Builtins.single_component_field?(field)
            component = Builtins::SWIZZLE_COMPONENTS.fetch(field)
            return "#{emit(node.receiver)}.#{%w[x y z w].fetch(component)}"
          end
          return super unless Builtins.swizzle?(field)

          indices = field.each_char.map { |component| Builtins::SWIZZLE_COMPONENTS.fetch(component) }
          "#{node.receiver.type}_swizzle#{indices.length}(#{emit(node.receiver)}, #{indices.join(', ')})"
        end

        def emit_float_operand(node)
          return super if node.type != :int || unsigned_literal?(node)

          "(float)(#{emit(node)})"
        end

        private

        def vector_math_call?(name, node)
          %i[length normalize dot].include?(name) && vector_type?(node.args.first&.type)
        end

        def vector_type?(type)
          %i[vec2 vec3 vec4].include?(type)
        end

        def vector_suffix(type)
          { vec2: "v2", vec3: "v3", vec4: "v4" }.fetch(type)
        end

        def emit_vector_binary_op(node)
          left_vector = vector_type?(node.left.type)
          right_vector = vector_type?(node.right.type)
          return unless left_vector || right_vector

          vector_type = left_vector ? node.left.type : node.right.type
          operation = profile.vector_ops.fetch(node.operator)

          if left_vector && right_vector
            suffix = %w[* /].include?(node.operator) ? "_components" : ""
            return emit_named_call("#{vector_type}_#{operation}#{suffix}", [node.left, node.right])
          end

          if left_vector
            return emit_named_call("#{vector_type}_#{operation}_scalar", [node.left, node.right])
          end

          emit_named_call("#{vector_type}_scalar_#{operation}", [node.left, node.right])
        end

        def emit_c_matrix_constructor(node)
          types = node.args.map(&:type)
          return emit(node.args.first) if types == [node.name]
          return emit_named_call("rlsl_columns_#{node.name}", node.args) if vector_type?(types.first)

          constructor = types.one? ? "rlsl_diagonal_#{node.name}" : profile.matrix_constructors.fetch(node.name)
          emit_named_call(constructor, node.args, expected_types: Array.new(types.length, :float))
        end

        def emit_c_vector_constructor(node)
          size = { vec2: 2, vec3: 3, vec4: 4 }.fetch(node.name.to_sym)
          component_count = node.args.sum { |argument| vector_size(argument.type) || 1 }
          component_count = size if node.args.length == 1 && !vector_type?(node.args.first.type)

          unless component_count == size
            raise TargetCapabilityError,
                  "#{node.name} constructor produces #{component_count} components on C, expected #{size}"
          end

          return "#{node.name}_splat(#{emit(node.args.first)})" if node.args.length == 1 && !vector_type?(node.args.first.type)
          return emit_named_call("#{node.name}_new", node.args) unless node.args.any? { |argument| vector_type?(argument.type) }

          signature = node.args.map { |argument| vector_type?(argument.type) ? argument.type : :float }.join("_")
          emit_named_call("#{node.name}_from_#{signature}", node.args)
        end

        def vector_size(type)
          { vec2: 2, vec3: 3, vec4: 4 }[type]
        end
      end
    end
  end
end
