# frozen_string_literal: true

module RLSL
  module Prism
    class ASTVisitor
      module DefinitionVisiting
        VISITORS = {}.tap do |visitors|
          visitors[::Prism::LocalVariableWriteNode] = :visit_local_variable_write if defined?(::Prism::LocalVariableWriteNode)
          visitors[::Prism::LocalVariableOperatorWriteNode] = :visit_local_variable_operator_write if defined?(::Prism::LocalVariableOperatorWriteNode)
          visitors[::Prism::LocalVariableReadNode] = :visit_local_variable_read if defined?(::Prism::LocalVariableReadNode)
          visitors[::Prism::ItLocalVariableReadNode] = :visit_it if defined?(::Prism::ItLocalVariableReadNode)
          visitors[::Prism::CallOperatorWriteNode] = :visit_call_operator_write if defined?(::Prism::CallOperatorWriteNode)
          visitors[::Prism::IndexOperatorWriteNode] = :visit_index_operator_write if defined?(::Prism::IndexOperatorWriteNode)
          visitors[::Prism::DefNode] = :visit_def if defined?(::Prism::DefNode)
          visitors[::Prism::GlobalVariableWriteNode] = :visit_global_variable_write if defined?(::Prism::GlobalVariableWriteNode)
          visitors[::Prism::ConstantWriteNode] = :visit_constant_write if defined?(::Prism::ConstantWriteNode)
          visitors[::Prism::MultiWriteNode] = :visit_multi_write if defined?(::Prism::MultiWriteNode)
          visitors[::Prism::LocalVariableTargetNode] = :visit_local_variable_target if defined?(::Prism::LocalVariableTargetNode)
        end.freeze

        private

        def visit_local_variable_write(node)
          name = node.name.to_sym
          if node.value.is_a?(::Prism::LocalVariableWriteNode)
            assignments = [*visit(node.value)]
            value = visit_local_variable_read(node.value)
            return assignments << attach_source_location(assign_local_variable(name, value), node.location)
          end

          assign_local_variable(name, normalize_expression(visit(node.value)))
        end

        def assign_local_variable(name, value)
          emitted_name = emitted_assignment_name(name)

          if known_variable?(name)
            IR::Assignment.new(IR::VarRef.new(emitted_name), value)
          else
            declare_variable(name)
            IR::VarDecl.new(name, value)
          end
        end

        def visit_local_variable_operator_write(node)
          name = node.name.to_sym
          operator = node.binary_operator.to_s
          value = normalize_expression(visit(node.value))

          unless known_variable?(name)
            raise UnsupportedSyntaxError, "Operator assignment requires an initialized variable: #{name}"
          end
          emitted_name = emitted_assignment_name(name)
          target = IR::VarRef.new(emitted_name)
          expr = IR::BinaryOp.new(operator, IR::VarRef.new(emitted_name), IR::Parenthesized.new(value))
          IR::Assignment.new(target, expr)
        end

        def visit_local_variable_read(node)
          name = node.name.to_sym
          emitted_name = fragment_parameter_reference?(name) ? emitted_parameter_name(name) : name
          type = infer_param_type(name) if fragment_parameter_reference?(name)
          unless known_variable?(name)
            raise UnsupportedSyntaxError, "#{name} may have no value here; assign it before the condition or loop that sets it"
          end

          IR::VarRef.new(emitted_name, type)
        end

        def visit_it(_node)
          IR::VarRef.new(@scope_context.innermost_parameter(@it_variables))
        end

        def visit_attribute_write(node)
          *indices, value = node.arguments.arguments
          target = if node.name == :[]=
                     element_target(node.receiver, indices)
                   else
                     component_target(node.receiver, node.name.to_s.delete_suffix("="))
                   end
          IR::Assignment.new(target, normalize_expression(visit(value)))
        end

        def visit_call_operator_write(node)
          update_target(node) { component_target(node.receiver, node.read_name.to_s) }
        end

        def visit_index_operator_write(node)
          update_target(node) { element_target(node.receiver, node.arguments&.arguments || []) }
        end

        def update_target(node)
          value = IR::Parenthesized.new(normalize_expression(visit(node.value)))
          IR::Assignment.new(yield, IR::BinaryOp.new(node.binary_operator.to_s, yield, value))
        end

        def element_target(receiver_node, indices)
          raise UnsupportedSyntaxError, "An element is assigned with one index" unless indices.one?

          IR::ArrayIndex.new(target_receiver(receiver_node), normalize_expression(visit(indices.first)))
        end

        # The local variable, or the element of one, that holds the assigned part.
        def target_receiver(node)
          return element_target(node.receiver, node.arguments&.arguments || []) if node.is_a?(::Prism::CallNode) && node.name == :[]

          receiver = visit(node)
          return receiver if receiver.is_a?(IR::VarRef) && receiver.type != :uniforms && known_variable?(node.name)

          raise UnsupportedSyntaxError, "Only components and elements of local variables can be assigned; copy the value to a variable first"
        end

        def component_target(receiver_node, component)
          receiver = target_receiver(receiver_node)
          unless Builtins.single_component_field?(component) || Builtins.swizzle?(component)
            raise UnsupportedSyntaxError, "Cannot assign to #{component}, which is not a vector component"
          end
          if component.each_char.uniq.length < component.length
            raise UnsupportedSyntaxError, "Cannot assign to #{component}, which repeats a component"
          end

          IR::FieldAccess.new(receiver, component)
        end

        def visit_def(node)
          params = extract_required_params(node.parameters)
          @inside_helper = true
          body = visit_with_scoped_vars(node.body, params: params)
          @inside_helper = false
          body = attach_source_location(body || IR::Block.new, node.location)
          IR::FunctionDefinition.new(node.name.to_sym, params, body)
        end

        def visit_global_variable_write(node)
          IR::GlobalDecl.new(node.name.to_s.sub(/^\$/, "").to_sym, visit(node.value), is_static: true)
        end

        def visit_constant_write(node)
          IR::GlobalDecl.new(node.name.to_sym, visit(node.value), is_const: true, is_static: true)
        end

        def visit_multi_write(node)
          if node.rest || !node.rights.empty?
            raise UnsupportedSyntaxError, "Splat multiple assignment is not supported"
          end

          declarations = []
          targets = node.lefts.map do |target|
            unless target.is_a?(::Prism::LocalVariableTargetNode)
              raise UnsupportedSyntaxError, "Multiple assignment only supports local variables"
            end

            name = target.name.to_sym
            declarations << !known_variable?(name)
            declare_variable(name) if declarations.last
            IR::VarRef.new(emitted_assignment_name(name))
          end

          IR::MultipleAssignment.new(targets, visit(node.value), declarations: declarations)
        end

        def visit_local_variable_target(node)
          name = node.name.to_sym
          declare_variable(name)
          IR::VarRef.new(name)
        end
      end
    end
  end
end
