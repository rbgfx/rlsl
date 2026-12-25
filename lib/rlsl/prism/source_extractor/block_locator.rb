# frozen_string_literal: true

require_relative "../node_traversal"
require_relative "../parameter_list"

module RLSL
  module Prism
    class SourceExtractor
      class BlockLocator
        def extract(source, start_line)
          extract_unit(source, start_line).to_source
        end

        def extract_unit(source, start_line, parameters: nil, source_name: "(shader block)")
          block = block_at_line(parse(source), start_line, parameters)
          raise SourceNotAvailable, "Unable to locate block source" unless block

          SourceUnit.from_block(block, source_name: source_name)
        end

        # Evaluated code can start at any line number, so the shape of the block has to identify it.
        def extract_evaluated_unit(source, location, parameters:, source_name:)
          first_line, first_column, last_line, last_column = location
          blocks = NodeTraversal.each(parse(source)).select do |node|
            node.is_a?(::Prism::BlockNode) &&
              node.location.start_column == first_column && node.location.end_column == last_column &&
              node.location.end_line - node.location.start_line == last_line - first_line &&
              parameter_names(node) == required_parameter_names(parameters)
          end
          raise SourceNotAvailable, "Unable to locate block source" if blocks.empty?
          if blocks.length > 1
            raise SourceNotAvailable, "Several shader blocks have the same size and position; evaluate them one at a time"
          end

          SourceUnit.from_block(blocks.first, source_name: source_name).tap do |unit|
            unit.line_offset += first_line - blocks.first.location.start_line
          end
        end

        private

        def parse(source)
          parsed = ::Prism.parse(source)
          raise SourceNotAvailable, "Unable to parse block source" unless parsed.success?

          parsed.value
        end

        def block_at_line(node, start_line, parameters)
          candidates = NodeTraversal.each(node).select do |current|
            current.is_a?(::Prism::BlockNode) && current.location.start_line == start_line
          end
          candidates.select! { |candidate| parameter_names(candidate) == required_parameter_names(parameters) } if parameters

          if candidates.length > 1
            raise SourceNotAvailable,
                  "Multiple shader blocks start on line #{start_line}; put each block on its own line"
          end

          candidates.first
        end

        def parameter_names(block)
          ParameterList.names(block.parameters)
        end

        def required_parameter_names(parameters)
          Array(parameters).filter_map { |_kind, name| name }
        end
      end
    end
  end
end
