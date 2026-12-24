# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class MSLEmitter < TargetEmitter
        PROFILE = TargetProfile.new(
          type_map: {
            float: "float",
            int: "int",
            bool: "bool",
            vec2: "float2",
            vec3: "float3",
            vec4: "float4",
            mat2: "float2x2",
            mat3: "float3x3",
            mat4: "float4x4",
            sampler2D: "texture2d<float>"
          },
          vector_constructors: {
            vec2: "float2",
            vec3: "float3",
            vec4: "float4"
          },
          matrix_constructors: {
            mat2: "float2x2",
            mat3: "float3x3",
            mat4: "float4x4"
          },
          texture_functions: {
            texture2D: "sample",
            texture: "sample",
            textureLod: "sample"
          },
          math_functions: {
            inversesqrt: "rsqrt",
            round: "rint",
            radians: "rlsl_radians",
            degrees: "rlsl_degrees"
          }
        ).freeze

        TEXTURE_PARAMETER_PREFIX = "_rlsl_texture_"

        protected

        def target
          :msl
        end

        def global_qualifier(node)
          return "constant " if module_scope?

          node.is_const ? "const " : ""
        end

        # Textures are kernel parameters and not fields of the uniform buffer.
        def uniform_parameters(uniforms)
          textures, values = uniforms.partition { |_name, type| type == :sampler2D }
          parameters = textures.map { |name, type| "#{type_name(type)} #{TEXTURE_PARAMETER_PREFIX}#{name}" }
          values.empty? ? parameters : ["constant Uniforms& _rlsl_u", *parameters]
        end

        def uniform_arguments(uniforms)
          textures, values = uniforms.partition { |_name, type| type == :sampler2D }
          arguments = textures.map { |name, type| IR::FieldAccess.new(uniform_reference, name, type) }
          values.empty? ? arguments : [uniform_reference, *arguments]
        end

        def emit_var_ref(node)
          node.type == :uniforms && module_scope? ? "_rlsl_u" : super
        end

        def component_names(field)
          field.to_s.tr("stpq", "xyzw")
        end

        def emit_vector_equality(node)
          "#{node.operator == '==' ? 'all' : 'any'}(#{emit(node.left)} #{node.operator} #{emit(node.right)})"
        end

        def emit_texture_call(name, node)
          if name == :textureSize
            texture = emit(node.args[0])
            return "float2(#{texture}.get_width(), #{texture}.get_height())"
          end
          return unless profile.texture_functions.key?(name) && node.args.length >= 2

          texture = emit(node.args[0])
          uv = emit(node.args[1])
          if name == :textureLod
            lod = emit_typed_argument(node.args[2], :float)
            return "#{texture}.sample(rlsl_texture_sampler, #{uv}, level(#{lod}))"
          end

          "#{texture}.sample(rlsl_texture_sampler, #{uv})"
        end

        def emit_func_call(node)
          return "int(sign(#{emit_float_operand(node.args.first)}))" if node.name.to_sym == :sign && node.type == :int
          return emit_named_call("rlsl_inverse_#{node.type}", node.args) if node.name.to_sym == :inverse
          if node.name.to_sym == :atan && node.args.length == 2
            return emit_named_call("atan2", node.args, expected_types: node.expected_arg_types)
          end

          super
        end

        def emit_field_access(node)
          if node.receiver.type == :uniforms && node.type == :sampler2D
            return module_scope? ? "#{TEXTURE_PARAMETER_PREFIX}#{node.field}" : ReservedNames.escape(node.field, target)
          end

          code = super
          return "(#{code} != 0)" if node.receiver.type == :uniforms && node.type == :bool

          code
        end

        def emit_tuple_value(node)
          expected_types = Array(current_return_type)
          elements = node.elements.each_with_index.map do |element, index|
            emit_typed_argument(element, expected_types[index])
          end.join(", ")
          "#{current_return_struct_name}{#{elements}}"
        end
      end
    end
  end
end
