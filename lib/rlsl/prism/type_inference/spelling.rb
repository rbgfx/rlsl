# frozen_string_literal: true

module RLSL
  module Prism
    module Spelling
      module_function

      # Ruby can be started without did_you_mean.
      def closest(name, candidates)
        return unless defined?(::DidYouMean::SpellChecker)

        ::DidYouMean::SpellChecker.new(dictionary: candidates).correct(name).first
      end
    end
  end
end
