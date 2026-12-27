# frozen_string_literal: true

module RLSL
  module Prism
    # Takes large constants with only numbers, or only vectors of numbers, out of a source before it is parsed. A mesh has
    # hundreds of thousands of them, and a node for each one takes seconds and a gigabyte of memory.
    class NumberTables
      FEWEST_ROWS = 64
      CONSTANT = /^([ \t]*[A-Z]\w*[ \t]*=[ \t]*)\[([^\[\]]*)\](?=[ \t]*$)(?!\s*\.)/
      INTEGER = /(-?(?:0|[1-9]\d{0,8}))/
      FLOAT = /(-?(?:0|[1-9]\d*)\.\d+(?:e[-+]?\d{1,2})?)/
      VECTORS = [2, 3, 4].to_h { |size| [size, /vec#{size}\(\s*#{([FLOAT] * size).join('\s*,\s*')}\s*\)/] }.freeze
      private_constant :FEWEST_ROWS, :CONSTANT, :INTEGER, :FLOAT, :VECTORS

      # The numbers of a table. Its sample is one element of the same shape.
      class Rows
        attr_reader :length

        def initialize(text, row, length)
          @text = text
          @row = row
          @length = length
        end

        # Writes every row in the way in which a target writes the sample.
        def write(sample)
          parts = sample.split(/\d\.5/, -1)
          return @text if parts.one?

          pattern = parts.each_with_index.map { |part, index| index.zero? ? part : "\\#{index}#{part}" }.join
          @text.gsub(@row, pattern)
        end
      end

      # The source without its tables, with the same lines.
      attr_reader :source

      def initialize(source)
        @tables = {}
        @source = source.valid_encoding? ? source.gsub(CONSTANT) { shorten($1, $2) || $& } : source
      end

      # Returns the literal for the name that stands for a table.
      def [](name)
        size, rows = @tables[name]
        return unless rows

        numbers = Array.new([size.to_i, 1].max) { |index| IR::Literal.new(index + 1.5, :float) }
        sample = { nil => IR::Literal.new(1, :int), 1 => numbers.first }.fetch(size) { IR::FuncCall.new(:"vec#{size}", numbers) }
        IR::ArrayLiteral.new([sample], rows: rows)
      end

      private

      def shorten(start, text)
        size = text[/\A\s*vec([234])\(/, 1]&.to_i || (1 if text.include?("."))
        length = size.to_i > 1 ? text.count("(") : text.count(",") + 1
        return if length < FEWEST_ROWS

        row = { nil => INTEGER, 1 => FLOAT }.fetch(size) { VECTORS.fetch(size) }
        return unless "#{text},".gsub(/\s*#{row}\s*,/, "").empty?

        name = :"number_table_#{@tables.length}"
        @tables[name] = [size, Rows.new(text, row, length)]
        "#{start}[#{name}#{"\n" * text.count("\n")}]"
      end
    end
  end
end
