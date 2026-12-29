# frozen_string_literal: true

module RLSL
  class BaseTranslator
    class CallParser
      def self.extract_group(segment, opening_index)
        depth = 0
        index = opening_index

        while index < segment.length
          case segment[index]
          when "(", "[", "{"
            depth += 1
          when ")", "]", "}"
            depth -= 1
            return [segment[(opening_index + 1)...index], index] if depth.zero?
          end

          index += 1
        end

        raise ArgumentError, "Unbalanced delimiter in translation source"
      end

      def self.split_arguments(arguments_source)
        arguments = []
        depth = 0
        start_index = 0

        arguments_source.each_char.with_index do |char, index|
          case char
          when "(", "[", "{"
            depth += 1
          when ")", "]", "}"
            depth -= 1
          when ","
            next unless depth.zero?

            arguments << arguments_source[start_index...index]
            start_index = index + 1
          end
        end

        tail = arguments_source[start_index..]
        return [] if arguments.empty? && tail.to_s.strip.empty?

        arguments << tail
      end
    end
  end
end
