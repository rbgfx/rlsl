# frozen_string_literal: true

module RLSL
  module Prism
    module Emitters
      class GLSLEmitter < TargetEmitter
        PROFILE = TargetProfile.new(
          type_map: {
            float: "float",
            int: "int",
            bool: "bool",
            vec2: "vec2",
            vec3: "vec3",
            vec4: "vec4",
            mat2: "mat2",
            mat3: "mat3",
            mat4: "mat4",
            sampler2D: "sampler2D"
          },
          vector_constructors: {
            vec2: "vec2",
            vec3: "vec3",
            vec4: "vec4"
          },
          matrix_constructors: {
            mat2: "mat2",
            mat3: "mat3",
            mat4: "mat4"
          },
          texture_functions: {
            texture2D: "texture2D",
            texture: "texture",
            textureLod: "textureLod"
          },
          math_functions: {
            atan2: "atan",
            round: "roundEven"
          }
        ).freeze

        protected

        def target
          :glsl
        end

        def function_qualifier
          ""
        end

        def global_qualifier(node)
          node.is_const ? "const " : ""
        end

        def static_initializer?(_node)
          module_scope? || super
        end

        # WebGL has only constant expressions behind const.
        def computed_qualifier
          ""
        end

        # WebGL has no initializers in braces.
        def emit_array_literal(node, **)
          element_type = TypeShapes.element_type(node.type)
          "#{type_name(element_type)}[](#{node.write { |element| emit_typed_argument(element, element_type) }})"
        end

        def emit_for_static_init(node, _for_static_init)
          emit(node)
        end

        # GLSL leaves % undefined for negative operands, while division is
        # defined to truncate as it does on the other targets.
        def emit_binary_op(node)
          return super unless node.operator == "%" && node.type == :int

          left = emit_with_precedence(node.left, "*", side: :right)
          right = emit_with_precedence(node.right, "*", side: :right)
          "(#{left} - #{left} / #{right} * #{right})"
        end

        def modulo_function(_type)
          "mod"
        end

        def emit_result_struct(func_name, types)
          fields = types.each_with_index.map { |type, index| "#{type_name(type)} v#{index};" }.join(" ")
          "struct #{func_name}_result { #{fields} };\n"
        end

        def emit_field_access(node)
          return ReservedNames.escape(node.field, target) if node.receiver.type == :uniforms && node.type == :sampler2D

          super
        end

        def emit_texture_call(name, node)
          return "vec2(textureSize(#{emit(node.args[0])}, 0))" if name == :textureSize
          return unless profile.texture_functions.key?(name) && node.args.length >= 2

          args = [node.args[0], node.args[1], node.args[2] || IR::Literal.new(0.0, :float)]
          emit_named_call("textureLod", args, expected_types: node.expected_arg_types)
        end

        def emit_func_call(node)
          return "clamp(#{emit_float_operand(node.args.first)}, 0.0, 1.0)" if node.name.to_sym == :saturate

          super
        end

        def emit_tuple_value(node)
          expected_types = Array(current_return_type)
          elements = node.elements.each_with_index.map do |element, index|
            emit_typed_argument(element, expected_types[index])
          end.join(", ")
          "#{current_return_struct_name}(#{elements})"
        end
      end
    end
  end
end
