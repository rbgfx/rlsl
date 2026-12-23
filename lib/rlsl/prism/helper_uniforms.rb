# frozen_string_literal: true

require_relative "ir/traversal"

module RLSL
  module Prism
    # C and MSL have no global uniforms, so their helpers receive the uniforms
    # that they or the helpers they call read.
    module HelperUniforms
      module_function

      # Records the uniforms, by name with their types, on every helper definition and call.
      # known holds the uniforms of helpers that are defined in another unit.
      def annotate(ir, known = {})
        functions = IR::Traversal.each(ir).grep(IR::FunctionDefinition)
        uniforms = spread(functions, known)
        functions.each { |function| function.uniforms = uniforms.fetch(function.name) }
        calls(ir).each { |call| call.uniforms = uniforms.fetch(call.name.to_sym, {}) }
      end

      def spread(functions, known)
        callees = functions.to_h { |function| [function.name, calls(function).map { |call| call.name.to_sym }] }
        uniforms = known.merge(functions.to_h { |function| [function.name, read_directly(function)] })
        loop do
          grown = uniforms.to_h do |name, types|
            [name, callees.fetch(name, []).reduce(types) { |all, callee| all.merge(uniforms.fetch(callee, {})) }]
          end
          return uniforms if grown == uniforms

          uniforms = grown
        end
      end
      private_class_method :spread

      def calls(node)
        IR::Traversal.each(node).select { |current| current.is_a?(IR::FuncCall) && current.helper? }
      end
      private_class_method :calls

      def read_directly(function)
        reads = IR::Traversal.each(function).select do |node|
          node.is_a?(IR::FieldAccess) && node.receiver.type == :uniforms
        end
        reads.to_h { |node| [node.field.to_sym, node.type] }
      end
      private_class_method :read_directly
    end
  end
end
