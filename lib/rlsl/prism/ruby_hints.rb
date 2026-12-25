# frozen_string_literal: true

module RLSL
  module Prism
    # What to write in a shader instead of Ruby that has no counterpart there.
    module RubyHints
      TEXT = "shaders have no text; write a color as vec3(1.0, 0.0, 0.0)"
      PRINT = "return the value as a color to look at it, as in vec3(x)"
      CONSTRUCTOR = "write vec2, vec3, or vec4, as in vec3(1.0, 0.0, 0.0)"

      SYNTAX = {
        "string" => TEXT,
        "interpolated string" => TEXT,
        "symbol" => TEXT,
        "nil" => "start with a number, as in 0.0",
        "local variable or write" => "assign the variable before you use it",
        "hash" => "use a variable for each value",
        "keyword hash" => "pass the arguments by position",
        "splat" => "write each argument",
        "range" => "compare with >= and <; ranges only work in loops and when",
        "begin" => "shaders have no exceptions; test the value with if",
        "case match" => "write when instead of in",
        "lambda" => "define a method in helpers",
        "instance variable write" => "use a local variable",
        "class variable write" => "use a local variable",
        "global variable operator write" => "use a local variable",
        "global variable or write" => "use a local variable"
      }.freeze

      BLOCKS = {
        map: "assign the elements of an array in a loop, as in a.length.times { |i| a[i] *= 2.0 }",
        sum: "add the elements in a loop, as in a.each { |x| total += x }",
        reduce: "combine the elements in a loop, as in a.each { |x| total += x }",
        inject: "combine the elements in a loop, as in a.each { |x| total += x }",
        upto: "write (1..3).each",
        step: "write a while loop",
        downto: "write a while loop"
      }.freeze

      METHODS = {
        puts: PRINT, p: PRINT, pp: PRINT, print: PRINT, printf: PRINT,
        to_s: PRINT, inspect: PRINT,
        rand: "write noise(frag_coord) for a random value in each pixel",
        raise: "shaders have no exceptions; return a color such as vec3(1.0, 0.0, 1.0)",
        sum: BLOCKS[:sum],
        push: "arrays have a fixed size; create one with Array.new(4, 0.0) and assign its elements",
        between?: "compare with >= and <=",
        zero?: "write x == 0.0",
        positive?: "write x > 0.0",
        negative?: "write x < 0.0",
        even?: "write i % 2 == 0",
        odd?: "write i % 2 != 0",
        modulo: "write a % b",
        fdiv: "write a / b, which gives a float for integers too",
        hypot: "write length(vec2(x, y))"
      }.freeze

      CONSTANTS = {
        Time: "uniforms hold the time, as in u.time",
        Vector: CONSTRUCTOR,
        Matrix: "write mat2, mat3, or mat4",
        M_PI: "write PI"
      }.freeze
    end
  end
end
