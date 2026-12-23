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
          }
        ).freeze

        protected

        def target
          :msl
        end

        def global_qualifier(node)
          return "constant " if module_scope?

          node.is_const ? "const " : ""
        end

        def emit_texture_call(name, node)
          return unless profile.texture_functions.key?(name) && node.args.length >= 2

          texture = emit(node.args[0])
          uv = emit(node.args[1])
          if name == :textureLod
            lod = emit_typed_argument(node.args[2], :float)
            return "#{texture}.sample(rlsl_texture_sampler, #{uv}, level(#{lod}))"
          end

          "#{texture}.sample(rlsl_texture_sampler, #{uv})"
        end

        def emit_binary_op(node)
          if node.operator == "%" && node.type == :float
            return "rlsl_mod(#{emit_float_operand(node.left)}, #{emit_float_operand(node.right)})"
          end

          super
        end

        def emit_func_call(node)
          if node.name.to_sym == :mod
            args = node.args.map { |argument| emit_float_operand(argument) }
            return "rlsl_mod(#{args.join(', ')})"
          end
          if node.name.to_sym == :atan && node.args.length == 2
            return emit_named_call("atan2", node.args, expected_types: node.expected_arg_types)
          end

          super
        end

        def emit_field_access(node)
          return ReservedNames.escape(node.field, target) if node.receiver.type == :uniforms && node.type == :sampler2D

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
