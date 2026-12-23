# frozen_string_literal: true

module RLSL
  class CodeGenerator
    # Matrices are stored by column, as in the GPU languages: the element in
    # column c and row r of an n-by-n matrix is m[c * n + r].
    module MatrixPrelude
      MATRIX_FUNCTION = /\brlsl_\w+_mat[234]\b/

      module_function

      # Returns nothing for shaders without matrices, to keep them fast to compile.
      def code_for(*sources)
        return "" if sources.none? { |source| source.match?(MATRIX_FUNCTION) }

        [2, 3, 4].map { |size| functions(size) }.join("\n")
      end

      def functions(size)
        matrix = "mat#{size}"
        vector = "vec#{size}"
        range = (0...size).to_a
        components = %w[x y z w].first(size)
        element = ->(name, column, row) { "#{name}.m[#{column * size + row}]" }
        elements = ->(&value) { "(#{matrix}){{#{range.product(range).map(&value).join(', ')}}}" }
        each_element = ->(&value) { "(#{matrix}){{#{Array.new(size * size, &value).join(', ')}}}" }
        scalars = Array.new(size * size) { |index| "e#{index}" }
        columns = range.map { |column| "c#{column}" }

        <<~C
          static inline #{matrix} rlsl_new_#{matrix}(#{scalars.map { |name| "float #{name}" }.join(', ')}) {
            return (#{matrix}){{#{scalars.join(', ')}}};
          }
          static inline #{matrix} rlsl_diagonal_#{matrix}(float s) {
            return #{elements.call { |column, row| column == row ? 's' : '0.0f' }};
          }
          static inline #{matrix} rlsl_columns_#{matrix}(#{columns.map { |name| "#{vector} #{name}" }.join(', ')}) {
            return #{elements.call { |column, row| "c#{column}.#{components[row]}" }};
          }
          static inline #{vector} rlsl_column_#{matrix}(#{matrix} a, int i) {
            int start = rlsl_clamp_int(i, 0, #{size - 1}) * #{size};
            return (#{vector}){#{range.map { |row| "a.m[start + #{row}]" }.join(', ')}};
          }
          static inline #{matrix} rlsl_add_#{matrix}(#{matrix} a, #{matrix} b) {
            return #{each_element.call { |index| "a.m[#{index}] + b.m[#{index}]" }};
          }
          static inline #{matrix} rlsl_sub_#{matrix}(#{matrix} a, #{matrix} b) {
            return #{each_element.call { |index| "a.m[#{index}] - b.m[#{index}]" }};
          }
          static inline #{matrix} rlsl_scale_#{matrix}(#{matrix} a, float s) {
            return #{each_element.call { |index| "a.m[#{index}] * s" }};
          }
          static inline #{matrix} rlsl_mul_#{matrix}(#{matrix} a, #{matrix} b) {
            return #{elements.call { |column, row| range.map { |k| "#{element.call('a', k, row)} * #{element.call('b', column, k)}" }.join(' + ') }};
          }
          static inline #{vector} rlsl_transform_#{matrix}(#{matrix} a, #{vector} v) {
            return (#{vector}){#{range.map { |row| range.map { |k| "#{element.call('a', k, row)} * v.#{components[k]}" }.join(' + ') }.join(', ')}};
          }
          static inline #{vector} rlsl_transform_left_#{matrix}(#{vector} v, #{matrix} a) {
            return (#{vector}){#{range.map { |column| range.map { |k| "v.#{components[k]} * #{element.call('a', column, k)}" }.join(' + ') }.join(', ')}};
          }
          static inline #{matrix} rlsl_transpose_#{matrix}(#{matrix} a) {
            return #{elements.call { |column, row| element.call('a', row, column) }};
          }
          static inline float rlsl_determinant_#{matrix}(#{matrix} a) {
            return #{determinant(size, range, range)};
          }
          static inline #{matrix} rlsl_inverse_#{matrix}(#{matrix} a) {
            float d = 1.0f / rlsl_determinant_#{matrix}(a);
            return #{elements.call { |column, row| "#{'-' if (column + row).odd?}#{determinant(size, range - [row], range - [column])} * d" }};
          }
        C
      end

      # Expands the determinant of the given columns and rows along the first column.
      def determinant(size, columns, rows)
        first, *rest = columns
        return "a.m[#{first * size + rows.first}]" if rest.empty?

        terms = rows.each_with_index.map do |row, index|
          "#{index.odd? ? '- ' : '+ '}a.m[#{first * size + row}] * #{determinant(size, rest, rows - [row])}"
        end
        "(#{terms.join(' ').delete_prefix('+ ')})"
      end
    end
  end
end
