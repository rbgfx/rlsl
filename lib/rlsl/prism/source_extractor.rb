# frozen_string_literal: true

require "prism"

require_relative "source_unit"
require_relative "source_extractor/block_locator"

module RLSL
  module Prism
    class SourceExtractor
      class SourceNotAvailable < RLSL::Error; end

      def initialize(block_locator = BlockLocator.new)
        @block_locator = block_locator
      end

      def extract(block)
        extract_unit(block).to_source
      end

      def extract_unit(block)
        file, line_num = block.source_location
        return extract_evaluated_unit(block, file) unless file && File.exist?(file)

        @block_locator.extract_unit(
          File.read(file),
          line_num,
          parameters: block.parameters,
          source_name: file
        )
      end

      private

      # IRB keeps the lines that it evaluates.
      def extract_evaluated_unit(block, file)
        code = RubyVM::InstructionSequence.of(block) if defined?(RubyVM::InstructionSequence)
        lines = code.script_lines if code.respond_to?(:script_lines)
        unless lines
          raise SourceNotAvailable,
                "Block source location not available; write the shader in a file, " \
                "or set RubyVM.keep_script_lines = true before you evaluate its code"
        end

        @block_locator.extract_evaluated_unit(
          lines.join,
          code.to_a[4].fetch(:code_location),
          parameters: block.parameters,
          source_name: file
        )
      end
    end
  end
end
