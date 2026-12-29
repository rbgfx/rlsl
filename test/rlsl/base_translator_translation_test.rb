# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/base_translator_test_case"

class BaseTranslatorTranslationTest < Test::Unit::TestCase
  def setup
    @translator = BaseTranslatorTestTranslator.new({ time: :float }, "helper code", "fragment code")
  end

  test "initializes with uniforms, helpers, and fragment code" do
    translator = BaseTranslatorTestTranslator.new({ time: :float }, "helpers", "fragment")
    assert_not_nil translator
  end

  test "translate applies type map" do
    translator = BaseTranslatorTestTranslator.new({}, "int x = 1;", "int y = 2;")
    result = translator.translate
    assert result.include?("integer x = 1;")
    assert result.include?("integer y = 2;")
  end

  test "translate applies func replacements" do
    translator = BaseTranslatorTestTranslator.new({}, "test_func(x)", "test_func(y)")
    result = translator.translate
    assert result.include?("replaced_func(x)")
    assert result.include?("replaced_func(y)")
  end

  test "translate rewrites nested calls without losing balanced arguments" do
    translator = RLSL::GLSL::Translator.new({}, "", "vec3_new(mix_f(a, b, t), sinf(x), cosf(y))")
    result = translator.translate

    assert result.include?("vec3(mix(a, b, t), sin(x), cos(y))")
  end

  test "translate leaves Prism-targeted snippets untouched" do
    targeted = RLSL::BaseTranslator::SourceSnippet.new(code: "int x = 1;", format: :target)
    translator = BaseTranslatorTestTranslator.new({}, targeted, targeted)

    result = translator.translate

    assert_include result, "HELPERS: int x = 1;"
    assert_include result, "FRAGMENT: int x = 1;"
  end

  test "translate leaves comments and strings unchanged" do
    translator = BaseTranslatorTestTranslator.new(
      {},
      "// test_func(x)\nconst char* label = \"test_func(y)\";",
      "test_func(z)"
    )

    result = translator.translate

    assert_include result, "// test_func(x)"
    assert_include result, "\"test_func(y)\""
    assert_include result, "replaced_func(z)"
  end

  test "calls are rewritten around the comments and strings between their arguments" do
    fragment = <<~C
      return vec3_new(sinf(1.0 /* the angle, in ( radians */), 0.0, // green
        cosf(0.5) // blue
      );
    C
    shader = RLSL.to_glsl(:commented) { fragment(:c) { fragment } }

    assert_include shader, <<~GLSL.gsub(/^(?=.)/, "    ")
      return vec3(sin(1.0 /* the angle, in ( radians */), 0.0, // green
        cos(0.5) // blue
      );
    GLSL
    assert_equal "a(/* no arguments */)", rewrite("test_func(/* no arguments */)").sub("replaced_func", "a")
    assert_equal "replaced_func(a // first\n, b)", rewrite("test_func(a // first\n , b)")
    assert_equal 'replaced_func(",)", b)', rewrite('test_func(",)", b)')
  end

  test "strings end at the first quote that has no backslash" do
    assert_equal %q("test_func(1)\\"test_func(2)" replaced_func(3)), rewrite(%q("test_func(1)\\"test_func(2)" test_func(3)))
    assert_equal %q("\\\\" replaced_func(1) "\\\\\\"test_func(2)"), rewrite(%q("\\\\" test_func(1) "\\\\\\"test_func(2)"))
    assert_equal %q('"' replaced_func(1) '"'), rewrite(%q('"' test_func(1) '"'))
    assert_equal %q("" replaced_func(1)), rewrite(%q("" test_func(1)))
    assert_raise(ArgumentError) { rewrite("\"\\\"") }
  end

  test "comments and directives end where C ends them" do
    assert_equal "/**/ replaced_func(1) /*/ test_func(2) */", rewrite("/**/ test_func(1) /*/ test_func(2) */")
    assert_equal "/* test_func(1) */replaced_func(2)", rewrite("/* test_func(1) */test_func(2)")
    assert_equal "// test_func(1)", rewrite("// test_func(1)")
    assert_equal "#define A test_func(1)", rewrite("#define A test_func(1)")
    assert_equal "#define A \\\n  test_func(1)\nreplaced_func(2)", rewrite("#define A \\\n  test_func(1)\ntest_func(2)")
    assert_equal "a;\n \t#define A test_func(1)\nb;", rewrite("a;\n \t#define A test_func(1)\nb;")
    assert_equal "a # replaced_func(1)", rewrite("a # test_func(1)")
    assert_equal "a;\nb # replaced_func(1)", rewrite("a;\nb # test_func(1)")
  end

  test "a directive ends at an empty line, and a comment behind its own stars" do
    assert_equal "#define A test_func(1) \\\n\nreplaced_func(1)", rewrite("#define A test_func(1) \\\n\ntest_func(1)")
    assert_equal "/*/ test_func(1) */ replaced_func(1)", rewrite("/*/ test_func(1) */ test_func(1)")
  end

  test "names what is not closed" do
    {
      "/* test_func(1)" => "Unterminated block comment in translation source",
      "/*/" => "Unterminated block comment in translation source",
      "\"test_func(1)" => "Unterminated string literal in translation source",
      "test_func(a, (b)" => "Unbalanced delimiter in translation source"
    }.each do |source, message|
      assert_equal message, assert_raise(ArgumentError) { rewrite(source) }.message
    end
  end

  test "splits arguments only at commas outside of brackets" do
    glsl = ->(code) { RLSL.to_glsl(:split) { fragment(:c) { code } } }
    assert_include glsl.call("vec2_add(f(a, b), c[g(1, 2)])"), "(f(a, b) + c[g(1, 2)])"
    assert_include glsl.call("sinf  (x) + sinf"), "sin(x) + sinf"
    [["vec2_add(a)", 1], ["vec2_add(a, b, c)", 3], ["vec2_add()", 0]].each do |code, count|
      error = assert_raise(ArgumentError) { glsl.call(code) }
      assert_equal "Expected 2 arguments for + rewrite, got #{count}", error.message
    end
  end

  test "generated code is indented without spaces on empty lines" do
    shader = RLSL.to_glsl(:indented) { fragment(:c) { "float a = 1.0;\n\n  float b = a;" } }
    assert_include shader, "{\n    float a = 1.0;\n\n      float b = a;\n}"
  end

  test "translate leaves block comments unchanged" do
    translator = BaseTranslatorTestTranslator.new({}, "/* int should stay test_func(a) */", "int y = 2;")
    result = translator.translate

    assert_include result, "/* int should stay test_func(a) */"
    assert_include result, "integer y = 2;"
  end

  test "translate leaves preprocessor directives unchanged" do
    source = "#define int test_func(x) \\\n+  test_func(x)\nint y = test_func(z);"
    translator = BaseTranslatorTestTranslator.new({}, source, "")

    result = translator.translate

    assert_include result, "#define int test_func(x)"
    assert_include result, "  test_func(x)"
    assert_include result, "integer y = replaced_func(z);"
  end

  test "translate handles nil helpers code" do
    translator = BaseTranslatorTestTranslator.new({}, nil, "fragment")
    result = translator.translate
    assert result.include?("HELPERS:")
    assert result.include?("FRAGMENT: fragment")
  end

  test "translate handles nil fragment code" do
    translator = BaseTranslatorTestTranslator.new({}, "helpers", nil)
    result = translator.translate
    assert result.include?("HELPERS: helpers")
    assert result.include?("FRAGMENT:")
  end

  test "translate handles empty strings" do
    translator = BaseTranslatorTestTranslator.new({}, "", "")
    result = translator.translate
    assert_kind_of String, result
  end

  test "uniform_type_to_target resolves supported scalar and vector types" do
    assert_equal "float", @translator.send(:uniform_type_to_target, :float)
    assert_equal "test_vec2", @translator.send(:uniform_type_to_target, :vec2)
    assert_equal "test_vec3", @translator.send(:uniform_type_to_target, :vec3)
    assert_equal "test_vec4", @translator.send(:uniform_type_to_target, :vec4)
    assert_equal "i32", @translator.send(:uniform_type_to_target, :int)
    assert_equal "i32", @translator.send(:uniform_type_to_target, :bool)
  end

  test "target_float_type returns float" do
    assert_equal "float", @translator.send(:target_float_type)
  end

  private

  def rewrite(code)
    BaseTranslatorTestTranslator.new({}, "", code).translate.delete_prefix("HELPERS: \nFRAGMENT: ")
  end
end
