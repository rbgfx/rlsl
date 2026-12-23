# frozen_string_literal: true

module RLSL
  module MSL
    METACO_AVAILABLE = begin
      require "metaco"
      true
    rescue LoadError
      false
    end
  end
end
