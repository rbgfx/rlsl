# frozen_string_literal: true

module RLSL
  module Prism
    module IR
      class Node
        attr_accessor :type
        attr_writer :location

        # The block runs when an error needs the location, because finding the line of every node takes long.
        def locate(&block)
          @location ||= block
        end

        def location
          @location = @location.call if @location.is_a?(Proc)
          @location
        end

        def self.visits(method_name)
          define_method(:accept) do |visitor|
            visitor.public_send(method_name, self)
          end
        end

        def accept(_visitor)
          raise NotImplementedError
        end
      end
    end
  end
end
