# frozen_string_literal: true

module RLSL
  module Prism
    class ASTVisitor
      module ExpressionVisiting
        VISITORS = {}.tap do |visitors|
          visitors[::Prism::IntegerNode] = :visit_integer if defined?(::Prism::IntegerNode)
          visitors[::Prism::FloatNode] = :visit_float if defined?(::Prism::FloatNode)
          visitors[::Prism::RationalNode] = :visit_rational if defined?(::Prism::RationalNode)
          visitors[::Prism::TrueNode] = :visit_true if defined?(::Prism::TrueNode)
          visitors[::Prism::FalseNode] = :visit_false if defined?(::Prism::FalseNode)
          visitors[::Prism::ParenthesesNode] = :visit_parentheses if defined?(::Prism::ParenthesesNode)
          visitors[::Prism::CallNode] = :visit_call if defined?(::Prism::CallNode)
          visitors[::Prism::AndNode] = :visit_and if defined?(::Prism::AndNode)
          visitors[::Prism::OrNode] = :visit_or if defined?(::Prism::OrNode)
          visitors[::Prism::NotNode] = :visit_not if defined?(::Prism::NotNode)
          visitors[::Prism::ArrayNode] = :visit_array if defined?(::Prism::ArrayNode)
          visitors[::Prism::ConstantReadNode] = :visit_constant_read if defined?(::Prism::ConstantReadNode)
          visitors[::Prism::ConstantPathNode] = :visit_constant_path if defined?(::Prism::ConstantPathNode)
          visitors[::Prism::GlobalVariableReadNode] = :visit_global_variable_read if defined?(::Prism::GlobalVariableReadNode)
        end.freeze

        CONVERSION_METHODS = { "to_i" => :int, "to_f" => :float }.freeze

        STATEMENT_NODES = Set[
          IR::VarDecl, IR::Assignment, IR::MultipleAssignment, IR::GlobalDecl,
          IR::ForLoop, IR::WhileLoop, IR::Return, IR::Break, IR::Next
        ].freeze

        private

        def visit_integer(node)
          IR::Literal.new(node.value, :int)
        end

        def visit_float(node)
          IR::Literal.new(node.value, :float)
        end

        def visit_rational(node)
          IR::Literal.new(node.value.to_f, :float)
        end

        def visit_true(_node)
          IR::BoolLiteral.new(true)
        end

        def visit_false(_node)
          IR::BoolLiteral.new(false)
        end

        def visit_parentheses(node)
          inner = visit(node.body)
          raise UnsupportedSyntaxError, "Parentheses need exactly one expression" unless single_statement_block?(inner)

          IR::Parenthesized.new(normalize_expression(inner.statements.first))
        end

        def visit_call(node)
          return visit_call_with_block(node) if node.block
          return visit_attribute_write(node) if node.attribute_write?
          return visit_array_new(node) if node.name == :new && node.receiver.is_a?(::Prism::ConstantReadNode) && node.receiver.name == :Array

          if node.name == :new && node.receiver
            raise UnsupportedSyntaxError, "Shaders have no objects; #{RubyHints::CONSTRUCTOR}"
          end

          visit_plain_call(node)
        end

        def visit_plain_call(node)
          method_name = node.name.to_s
          receiver = normalize_expression(visit(node.receiver)) if node.receiver && !math_module?(node.receiver)
          args = node.arguments&.arguments&.map { |arg| normalize_expression(visit(arg)) } || []

          if parameter_reference_call?(method_name, receiver, args)
            if @inside_helper && %w[frag_coord resolution].include?(method_name)
              raise UnsupportedSyntaxError, "#{method_name} is only available in the fragment; pass it to the helper"
            end

            return IR::VarRef.new(emitted_parameter_name(method_name), infer_param_type(method_name))
          end
          return IR::UnaryOp.new("-", receiver) if method_name == "-@" && receiver
          return IR::UnaryOp.new("!", receiver) if method_name == "!" && receiver && args.empty?
          return IR::UnaryOp.new("~", receiver) if method_name == "~" && receiver
          return visit_receiver_call(method_name, receiver) if receiver_without_arguments?(node, receiver, args)
          return IR::BinaryOp.new(method_name, receiver, args.first) if binary_operator_call?(method_name, receiver, args)
          return IR::ArrayIndex.new(receiver, args.first) if method_name == "[]" && receiver && args.length == 1

          IR::FuncCall.new(method_name.to_sym, [receiver, *args].compact)
        end

        def visit_and(node)
          left = normalize_expression(visit(node.left))
          right = normalize_expression(visit(node.right))
          IR::BinaryOp.new("&&", left, right, :bool)
        end

        def visit_or(node)
          left = normalize_expression(visit(node.left))
          right = normalize_expression(visit(node.right))
          IR::BinaryOp.new("||", left, right, :bool)
        end

        def visit_not(node)
          operand = normalize_expression(visit(node.expression))
          IR::UnaryOp.new("!", operand, :bool)
        end

        def visit_array(node)
          raise UnsupportedSyntaxError, "An array needs at least one element" if node.elements.empty?

          first = node.elements.first
          table = @number_tables[first.name] if first.is_a?(::Prism::CallNode)
          return table if table

          elements = node.elements.map { |elem| normalize_expression(visit(elem)) }
          IR::ArrayLiteral.new(elements)
        end

        def visit_array_new(node)
          size, value = node.arguments&.arguments
          unless value && size.is_a?(::Prism::IntegerNode) && size.value.positive?
            raise UnsupportedSyntaxError, "Array.new needs a positive literal size and a value, as in Array.new(4, 0.0)"
          end

          IR::ArrayLiteral.new(Array.new(size.value) { normalize_expression(visit(value)) })
        end

        def visit_constant_read(node)
          name = node.name.to_s
          return IR::Constant.new(name.to_sym, :float) if %w[PI TAU].include?(name)

          IR::VarRef.new(name.to_sym)
        end

        def visit_constant_path(node)
          path_parts = []
          current = node
          while current.is_a?(::Prism::ConstantPathNode)
            path_parts.unshift(current.name.to_s)
            current = current.parent
          end
          path_parts.unshift(current.name.to_s) if current.respond_to?(:name)

          if path_parts.first == "Math" && %w[PI TAU].include?(path_parts.last) && path_parts.length == 2
            return IR::Constant.new(path_parts.last.to_sym, :float)
          end

          IR::VarRef.new(path_parts.join("_").to_sym)
        end

        def visit_global_variable_read(node)
          IR::VarRef.new(node.name.to_s.sub(/^\$/, "").to_sym, global: true)
        end

        def normalize_expression(node)
          if [*node].any? { |part| statement?(part) }
            raise UnsupportedSyntaxError, "An assignment or a loop cannot be used as a value"
          end
          return node unless node.is_a?(IR::IfStatement)

          then_expr = extract_if_branch_expr(node.then_branch)
          else_expr = extract_if_branch_expr(node.else_branch)
          unless then_expr && else_expr
            raise UnsupportedSyntaxError, "Unsupported if-expression: branches must be single expressions"
          end

          IR::Ternary.new(node.condition, then_expr, else_expr).tap do |ternary|
            ternary.location = node.location
          end
        end

        def extract_if_branch_expr(branch)
          return nil unless branch
          return nil if branch.is_a?(IR::Block) && !single_statement_block?(branch)

          expression = branch.is_a?(IR::Block) ? branch.statements.first : branch
          return nil if statement?(expression)

          normalize_expression(expression)
        end

        def statement?(node)
          STATEMENT_NODES.include?(node.class)
        end

        def single_statement_block?(node)
          node.is_a?(IR::Block) && node.statements.length == 1
        end

        def parameter_reference_call?(method_name, receiver, args)
          !receiver && args.empty? &&
            (parameter_reference?(method_name.to_sym) || infer_param_type(method_name.to_sym))
        end

        def receiver_without_arguments?(node, receiver, args)
          receiver && args.empty? && !node.arguments
        end

        def visit_receiver_call(method_name, receiver)
          return IR::FieldAccess.new(receiver, method_name) if receiver.type == :uniforms
          return receiver if method_name == "freeze"
          if receiver.is_a?(IR::ArrayLiteral) && %w[min max].include?(method_name)
            return fold_elements(method_name.to_sym, receiver.elements)
          end

          function = CONVERSION_METHODS.fetch(method_name, method_name.to_sym)
          return IR::FuncCall.new(function, [receiver]) if Builtins.function?(function)

          IR::FieldAccess.new(receiver, method_name)
        end

        # Math.sin is sin in a shader.
        def math_module?(node)
          node.is_a?(::Prism::ConstantReadNode) && node.name == :Math
        end

        def fold_elements(function, elements)
          elements.reduce { |result, element| IR::FuncCall.new(function, [result, element]) }
        end

        def binary_operator_call?(method_name, receiver, args)
          BINARY_OPERATORS.include?(method_name) && receiver && args.length == 1
        end
      end
    end
  end
end
