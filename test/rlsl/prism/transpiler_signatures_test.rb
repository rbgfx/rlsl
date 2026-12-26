# frozen_string_literal: true

require_relative "../../test_helper"

class PrismTranspilerApplySignaturesTest < Test::Unit::TestCase
  test "apply_function_signatures does nothing for non-block" do
    transpiler = RLSL::Prism::Transpiler.new

    transpiler.send(:apply_function_signatures, nil, {})
    transpiler.send(:apply_function_signatures, RLSL::Prism::IR::Literal.new(1.0), {})
  end

  test "apply_function_signatures updates function definitions" do
    transpiler = RLSL::Prism::Transpiler.new

    func_def = RLSL::Prism::IR::FunctionDefinition.new(
      :my_func,
      [:x],
      RLSL::Prism::IR::Block.new([RLSL::Prism::IR::Return.new(RLSL::Prism::IR::VarRef.new(:x))])
    )
    block = RLSL::Prism::IR::Block.new([func_def])

    signatures = { my_func: { returns: :vec3, params: { x: :float } } }
    transpiler.send(:apply_function_signatures, block, signatures)

    assert_equal :vec3, func_def.return_type
    assert_equal({ x: :float }, func_def.param_types)
  end

  test "apply_function_signatures rejects functions without signatures" do
    transpiler = RLSL::Prism::Transpiler.new

    func_def = RLSL::Prism::IR::FunctionDefinition.new(
      :unknown_func,
      [],
      RLSL::Prism::IR::Block.new([])
    )
    block = RLSL::Prism::IR::Block.new([func_def])

    error = assert_raise(RLSL::Prism::SignatureError) do
      transpiler.send(:apply_function_signatures, block, { other_func: { returns: :float } })
    end
    assert_include error.message, "requires an explicit signature"
  end

  test "the error for a missing signature shows the line to write" do
    error = assert_raise(RLSL::Prism::SignatureError) do
      RLSL.to_glsl(:missing_signature) do
        helpers_source("def circle(p, r)\n  length(p) - r\nend\ndef one\n  1.0\nend")
        fragment_source("|p, res, u| vec3(circle(p, 5.0))")
      end
    end
    assert_include error.message, "functions { define :circle, returns: :float, params: { p: :float, r: :float } }"
  end
end
