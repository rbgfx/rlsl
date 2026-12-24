# frozen_string_literal: true

module RLSL
  module Prism
    class CallTypeResolver
      def initialize(custom_functions:, call_validator:, helpers: {}, uniforms: {}, variables: -> { [] })
        @custom_functions = custom_functions
        @helpers = helpers
        @call_validator = call_validator
        @uniforms = uniforms
        @variables = variables
      end

      def resolve(node)
        name = node.name.to_sym
        custom_function = @custom_functions[name]
        # Ruby parses the name of an unknown variable as a call without arguments.
        sig = Builtins.function_signature(name) unless node.args.empty? && node.receiver.nil? && @uniforms.key?(name)
        return resolve_builtin(node, sig) if sig && !(custom_function && (sig[:replaceable] || @helpers.key?(name)))
        return resolve_custom(node, custom_function) if custom_function

        raise SignatureError, "Unknown shader function #{name}#{unknown_name_hint(name, node.args)}"
      end

      private

      def unknown_name_hint(name, args)
        return " (did you mean u.#{name}?)" if args.empty? && @uniforms.key?(name)
        # A lone p is more likely a missing variable than a print.
        return " (#{RubyHints::METHODS[name]})" if RubyHints::METHODS.key?(name) && !(name == :p && args.empty?)

        others = args.empty? ? @variables.call : Builtins::FUNCTIONS.keys
        closest = Spelling.closest(name, @custom_functions.keys + others)
        return " (did you mean #{closest}?)" if closest

        " (declare a uniform to use a Ruby variable from outside the shader)" if args.empty?
      end

      def resolve_builtin(node, signature)
        arg_types = effective_arg_types(node)
        @call_validator.validate_builtin!(node, arg_types, signature)
        reject_misused_arguments!(node, arg_types, signature)
        return resolve_componentwise(node, signature, arg_types) if signature.key?(:componentwise)

        return_type = Builtins.resolve_return_type(signature[:returns], arg_types)
        unless return_type
          raise SignatureError, "Incompatible argument types for #{node.name}: #{arg_types.join(', ')}"
        end

        node.expected_arg_types = signature[:args].first(arg_types.length)
        return_type
      end

      def reject_misused_arguments!(node, arg_types, signature)
        arg_types.zip(signature[:args]) do |type, expected|
          hint = TypeShapes.misuse_hint(type) unless expected == type
          raise SignatureError, "Cannot pass #{type} to #{node.name}; #{hint}" if hint
        end
      end

      def resolve_componentwise(node, signature, arg_types)
        vector = arg_types.find { |type| Builtins.vector_type?(type) }
        return_type = vector || Builtins.resolve_return_type(signature[:returns], arg_types)
        node.expected_arg_types = if signature[:scalar_overload]
                                    Builtins.componentwise_arg_types(signature, arg_types)
                                  else
                                    Array.new(arg_types.length, return_type)
                                  end
        return_type
      end

      def resolve_custom(node, signature)
        @call_validator.validate_custom!(node.name, effective_arg_types(node), signature)
        node.helper = @helpers.fetch(node.name.to_sym, :declared)
        node.expected_arg_types = signature[:params]&.values || []
        signature[:returns]
      end

      def effective_arg_types(node)
        types = node.args.map(&:type)
        node.receiver ? [node.receiver.type, *types] : types
      end
    end
  end
end
