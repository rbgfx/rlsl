# frozen_string_literal: true

require "set"

require_relative "ir/traversal"

module RLSL
  module Prism
    # GLSL, WGSL, and MSL keep textures beside the variables, so a variable
    # with the name of a texture can hide it from the code that reads it.
    module HiddenTextures
      module_function

      # Returns the variable names that need another name on the target.
      def find(ir, uniforms, target)
        textures = uniforms.filter_map { |name, type| name.to_sym if type == :sampler2D }
        return Set.new if textures.empty? || target == :c

        functions = IR::Traversal.each(ir).grep(IR::FunctionDefinition)
        # Textures are parameters of the MSL fragment, and have a prefix in helpers.
        return functions.empty? ? textures.to_set : Set.new if target == :msl

        (functions.empty? ? [ir] : functions).each_with_object(Set.new) { |unit, hidden| walk(unit, Set.new, hidden, target) }
      end

      def walk(node, variables, hidden, target)
        variables.merge(names_before(node))
        IR::Traversal.child_nodes(node).each { |child| walk(child, variables, hidden, target) }
        case node
        when IR::VarDecl then variables << node.name
        when IR::MultipleAssignment then variables.merge(node.targets.map(&:name))
        when IR::FieldAccess
          return unless node.type == :sampler2D

          names = target == :wgsl ? [node.field.to_sym, :"#{node.field}_sampler"] : [node.field.to_sym]
          hidden.merge(names & variables.to_a)
        end
      end
      private_class_method :walk

      def names_before(node)
        case node
        when IR::FunctionDefinition then node.params
        when IR::ForLoop then [node.variable]
        when IR::IfStatement then node.hoisted_variables.keys
        else []
        end
      end
      private_class_method :names_before
    end
  end
end
