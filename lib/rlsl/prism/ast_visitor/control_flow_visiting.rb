# frozen_string_literal: true

module RLSL
  module Prism
    class ASTVisitor
      module ControlFlowVisiting
        VISITORS = {}.tap do |visitors|
          visitors[::Prism::BlockNode] = :visit_block if defined?(::Prism::BlockNode)
          visitors[::Prism::LambdaNode] = :visit_lambda if defined?(::Prism::LambdaNode)
          visitors[::Prism::IfNode] = :visit_if if defined?(::Prism::IfNode)
          visitors[::Prism::ElseNode] = :visit_else if defined?(::Prism::ElseNode)
          visitors[::Prism::UnlessNode] = :visit_unless if defined?(::Prism::UnlessNode)
          visitors[::Prism::CaseNode] = :visit_case if defined?(::Prism::CaseNode)
          visitors[::Prism::ReturnNode] = :visit_return if defined?(::Prism::ReturnNode)
          visitors[::Prism::ForNode] = :visit_for if defined?(::Prism::ForNode)
          visitors[::Prism::WhileNode] = :visit_while if defined?(::Prism::WhileNode)
          visitors[::Prism::UntilNode] = :visit_until if defined?(::Prism::UntilNode)
          visitors[::Prism::BreakNode] = :visit_break if defined?(::Prism::BreakNode)
          visitors[::Prism::NextNode] = :visit_next if defined?(::Prism::NextNode)
        end.freeze

        private

        def visit_block(node)
          visit_with_scoped_vars(node.body, params: extract_block_params(node))
        end

        def visit_lambda(node)
          visit_block(node)
        end

        def visit_if(node)
          condition = visit(node.predicate)
          hoisted_variables = hoist_branch_variables(node)
          then_branch = visit_with_scoped_vars(node.statements)
          else_branch = node.subsequent ? visit_with_scoped_vars(node.subsequent) : nil

          IR::IfStatement.new(condition, then_branch, else_branch, hoisted_variables: hoisted_variables)
        end

        def visit_else(node)
          visit(node.statements)
        end

        def visit_unless(node)
          condition = IR::UnaryOp.new("!", visit(node.predicate))
          hoisted_variables = hoist_branch_variables(node)
          then_branch = visit_with_scoped_vars(node.statements)
          else_branch = node.else_clause ? visit_with_scoped_vars(node.else_clause) : nil

          IR::IfStatement.new(condition, then_branch, else_branch, hoisted_variables: hoisted_variables)
        end

        def visit_case(node)
          hoisted_variables = hoist_branch_variables(node)
          else_branch = node.else_clause && visit_with_scoped_vars(node.else_clause)

          node.conditions.reverse.each_with_index.reduce(else_branch) do |following, (clause, index)|
            IR::IfStatement.new(
              visit_when_conditions(node.predicate, clause),
              visit_with_scoped_vars(clause.statements) || IR::Block.new,
              following,
              hoisted_variables: index == node.conditions.length - 1 ? hoisted_variables : {}
            )
          end
        end

        def visit_when_conditions(predicate, clause)
          clause.conditions.map { |condition| visit_when_condition(predicate, condition) }
                .reduce { |left, right| IR::BinaryOp.new("||", left, right, :bool) }
        end

        def visit_when_condition(predicate, condition)
          return normalize_expression(visit(condition)) unless predicate

          bounds = if condition.is_a?(::Prism::RangeNode)
                     [[">=", condition.left], [condition.exclude_end? ? "<" : "<=", condition.right]].select(&:last)
                   else
                     [["==", condition]]
                   end
          comparisons = bounds.map do |operator, bound|
            value = IR::Parenthesized.new(normalize_expression(visit(predicate)))
            IR::BinaryOp.new(operator, value, normalize_expression(visit(bound)), :bool)
          end
          comparisons.reduce { |left, right| IR::BinaryOp.new("&&", left, right, :bool) }
        end

        def visit_return(node)
          arguments = node.arguments&.arguments || []
          if arguments.length > 1
            raise UnsupportedSyntaxError, "Returning multiple values requires an explicitly declared tuple helper"
          end

          expr = arguments.empty? ? nil : normalize_expression(visit(arguments.first))
          IR::Return.new(expr)
        end

        def visit_for(node)
          range = range_literal(node.collection)
          raise UnsupportedSyntaxError, "for only supports ranges, such as 0...4" unless range

          visit_range_loop(range, node.index.name.to_sym, node.statements)
        end

        def visit_range_loop(range, variable, statements)
          raise UnsupportedSyntaxError, "A loop over a range needs both bounds" unless range.left && range.right

          range_start = visit(range.left)
          range_end = visit(range.right)
          body = visit_with_scoped_vars(statements, params: [variable]) || IR::Block.new
          IR::ForLoop.new(variable, range_start, range_end, body, exclude_end: range.exclude_end?)
        end

        def visit_call_with_block(node)
          if infinite_loop?(node)
            return IR::WhileLoop.new(IR::BoolLiteral.new(true), visit_with_scoped_vars(node.block.body) || IR::Block.new)
          end
          if node.name == :each && (range = range_literal(node.receiver))
            variable = extract_block_params(node.block).first || next_implicit_loop_variable
            return visit_range_loop(range, variable, node.block.body)
          end
          return visit_array_loop(node) if %i[each each_with_index].include?(node.name) && node.receiver
          unless times_loop?(node)
            raise UnsupportedSyntaxError,
                  "Blocks are only supported for Integer#times, each, Array#each_with_index, and loop"
          end

          count = visit(node.receiver)
          block_params = extract_block_params(node.block)
          var_name = block_params.first || next_implicit_loop_variable
          block = visit_with_scoped_vars(node.block.body, params: [var_name]) || IR::Block.new
          IR::ForLoop.new(var_name, IR::Literal.new(0, :int), count, block)
        end

        def visit_array_loop(node)
          array = normalize_expression(visit(node.receiver))
          unless array.is_a?(IR::VarRef)
            declaration = IR::VarDecl.new(next_implicit_loop_variable, array)
            array = IR::VarRef.new(declaration.name)
          end
          element, index = extract_block_params(node.block)
          index = next_implicit_loop_variable unless index && node.name == :each_with_index
          body = visit_with_scoped_vars(node.block.body, params: [element, index].compact) || IR::Block.new
          read = IR::VarDecl.new(element, IR::ArrayIndex.new(array, IR::VarRef.new(index))) if element
          length = IR::FuncCall.new(:length, [array])
          loop = IR::ForLoop.new(index, IR::Literal.new(0, :int), length, IR::Block.new([read, *body.statements].compact))
          [declaration, attach_source_location(loop, node.location)].compact
        end

        def visit_while(node)
          condition = visit(node.predicate)
          body = visit_with_scoped_vars(node.statements) || IR::Block.new
          IR::WhileLoop.new(condition, body)
        end

        def visit_until(node)
          condition = IR::UnaryOp.new("!", visit(node.predicate))
          body = visit_with_scoped_vars(node.statements) || IR::Block.new
          IR::WhileLoop.new(condition, body)
        end

        def visit_break(_node)
          IR::Break.new
        end

        def visit_next(node)
          raise UnsupportedSyntaxError, "next cannot pass a value to a loop" if node.arguments

          IR::Next.new
        end

        def infinite_loop?(node)
          node.name == :loop && node.receiver.nil? && node.arguments.nil? && node.block.is_a?(::Prism::BlockNode)
        end

        def range_literal(node)
          node = node.body.body.first if node.is_a?(::Prism::ParenthesesNode) && node.body.is_a?(::Prism::StatementsNode)
          node if node.is_a?(::Prism::RangeNode)
        end

        def times_loop?(node)
          node.name.to_s == "times" && node.receiver
        end

        def hoist_branch_variables(node)
          definitely_assigned_names(node).each_with_object({}) do |name, variables|
            next if known_variable?(name)

            declare_variable(name)
            variables[name] = nil
          end
        end

        def definitely_assigned_names(node)
          return Set.new unless node

          case node
          when ::Prism::StatementsNode
            node.body.each_with_object(Set.new) do |statement, names|
              names.merge(definitely_assigned_names(statement))
            end
          when ::Prism::LocalVariableWriteNode, ::Prism::LocalVariableOperatorWriteNode
            Set[node.name.to_sym] | definitely_assigned_names(node.value)
          when ::Prism::MultiWriteNode
            Set.new(node.lefts.grep(::Prism::LocalVariableTargetNode).map { |target| target.name.to_sym })
          when ::Prism::IfNode
            definitely_assigned_names(node.statements) & definitely_assigned_names(node.subsequent)
          when ::Prism::UnlessNode
            definitely_assigned_names(node.statements) & definitely_assigned_names(node.else_clause)
          when ::Prism::CaseNode
            [*node.conditions, node.else_clause].map { |branch| definitely_assigned_names(branch) }.reduce(:&)
          when ::Prism::ElseNode, ::Prism::WhenNode
            definitely_assigned_names(node.statements)
          else
            Set.new
          end
        end
      end
    end
  end
end
