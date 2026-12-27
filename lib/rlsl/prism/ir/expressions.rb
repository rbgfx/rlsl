# frozen_string_literal: true

module RLSL
  module Prism
    module IR
      class Block < Node
        attr_reader :statements

        visits :visit_block

        def initialize(statements = [])
          super()
          @statements = statements
        end
      end

      class VarDecl < Node
        attr_reader :name, :initializer
        attr_accessor :mutable

        visits :visit_var_decl

        def initialize(name, initializer, type = nil, mutable: false)
          super()
          @name = name
          @initializer = initializer
          @type = type
          @mutable = mutable
        end
      end

      class VarRef < Node
        attr_reader :name

        visits :visit_var_ref

        def initialize(name, type = nil, global: false)
          super()
          @name = name
          @type = type
          @global = global
        end

        def global?
          @global
        end
      end

      class Literal < Node
        attr_reader :value

        visits :visit_literal

        def initialize(value, type = nil)
          super()
          @value = value
          @type = type || (value.is_a?(Float) ? :float : :int)
        end
      end

      class BoolLiteral < Node
        attr_reader :value

        visits :visit_bool_literal

        def initialize(value)
          super()
          @value = value
          @type = :bool
        end
      end

      class BinaryOp < Node
        attr_reader :operator, :left, :right

        visits :visit_binary_op

        def initialize(operator, left, right, type = nil)
          super()
          @operator = operator
          @left = left
          @right = right
          @type = type
        end
      end

      class UnaryOp < Node
        attr_reader :operator, :operand

        visits :visit_unary_op

        def initialize(operator, operand, type = nil)
          super()
          @operator = operator
          @operand = operand
          @type = type
        end
      end

      class FuncCall < Node
        attr_reader :name, :args, :receiver
        attr_accessor :expected_arg_types
        attr_accessor :helper
        attr_accessor :uniforms

        visits :visit_func_call

        def initialize(name, args = [], receiver = nil, type = nil)
          super()
          @name = name
          @args = args
          @receiver = receiver
          @helper = nil
          @uniforms = {}
          @expected_arg_types = []
          @type = type
        end

        def helper?
          !helper.nil?
        end

        # The number of elements when this is a call such as values.length.
        def array_length
          type = args.first&.type
          type.element_count if name == :length && args.one? && TypeShapes.array?(type)
        end
      end

      class FieldAccess < Node
        attr_reader :receiver, :field

        visits :visit_field_access

        def initialize(receiver, field, type = nil)
          super()
          @receiver = receiver
          @field = field
          @type = type
        end
      end

      class Swizzle < Node
        attr_reader :receiver, :components

        visits :visit_swizzle

        def initialize(receiver, components, type = nil)
          super()
          @receiver = receiver
          @components = components
          @type = type
        end
      end

      class Ternary < Node
        attr_reader :condition, :then_expr, :else_expr

        visits :visit_ternary

        def initialize(condition, then_expr, else_expr, type = nil)
          super()
          @condition = condition
          @then_expr = then_expr
          @else_expr = else_expr
          @type = type
        end
      end

      class Constant < Node
        attr_reader :name

        visits :visit_constant

        def initialize(name, type = :float)
          super()
          @name = name
          @type = type
        end
      end

      class Parenthesized < Node
        attr_reader :expression

        visits :visit_parenthesized

        def initialize(expression)
          super()
          @expression = expression
          @type = expression&.type
        end
      end

      class ArrayLiteral < Node
        VECTORS = %i[vec2 vec3 vec4].freeze
        private_constant :VECTORS

        attr_reader :elements

        visits :visit_array_literal

        # With rows from NumberTables, elements holds only a sample of them.
        def initialize(elements, type = nil, rows: nil)
          super()
          @elements = elements
          @type = type
          @rows = rows
        end

        def length = (@rows || @elements).length

        # Joins the code that the block returns for each element.
        def write(&block) = @rows ? @rows.write(yield(@elements.first)) : @elements.map(&block).join(", ")

        # One element of each shape when all are numbers or vectors of numbers, and otherwise every element. What holds for
        # the shape of an element holds for all of the same shape, so tables with thousands of rows are checked at once.
        def samples
          @samples ||= begin
            shapes = {}
            plain = @elements.all? do |element|
              shape = shape_of(element)
              shapes[shape] ||= element if shape
            end
            plain ? shapes.values : @elements
          end
        end

        private

        def shape_of(node)
          case node
          when Literal then node.type
          when UnaryOp
            operand = shape_of(node.operand)
            [node.operator, operand] if operand
          when FuncCall
            return if node.receiver || !VECTORS.include?(node.name)

            arguments = node.args.map { |argument| shape_of(argument) }
            [node.name, *arguments] if arguments.all?
          end
        end
      end

      class ArrayIndex < Node
        attr_reader :array, :index

        visits :visit_array_index

        def initialize(array, index, type = nil)
          super()
          @array = array
          @index = index
          @type = type
        end
      end
    end
  end
end
