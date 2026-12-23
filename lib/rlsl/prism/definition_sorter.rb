# frozen_string_literal: true

require "set"

require_relative "ir/traversal"

module RLSL
  module Prism
    # Ruby methods may call methods defined below them, but C, GLSL, and MSL
    # need every function and constant declared before its first use.
    class DefinitionSorter
      def sort(block)
        return block unless block.is_a?(IR::Block)

        @functions = index(block, IR::FunctionDefinition)
        @globals = index(block, IR::GlobalDecl)
        @visited = Set.new.compare_by_identity
        ordered = []
        block.statements.each { |statement| append(statement, ordered) }

        IR::Block.new(ordered).tap { |sorted| sorted.location = block.location }
      end

      private

      def index(block, node_class)
        block.statements.grep(node_class).to_h { |statement| [statement.name, statement] }
      end

      def append(statement, ordered)
        return unless @visited.add?(statement)

        dependencies(statement).each { |dependency| append(dependency, ordered) }
        ordered << statement
      end

      def dependencies(statement)
        IR::Traversal.each(statement).filter_map do |node|
          case node
          when IR::FuncCall then @functions[node.name]
          when IR::VarRef then @globals[node.name]
          end
        end
      end
    end
  end
end
