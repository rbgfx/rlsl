# Changelog

## 1.8.0 - 2026-12-30

- Fixed: shaders compile when the user may not write to the cache, for example in a container with a read-only file system. They use compiled shaders of the cache, or a temporary folder.
- Changed: without `make` or a C compiler, the error says what to install.
- Fixed: threads that compile shaders at the same time under Bundler keep the environment variables of the program. It could lose `RUBYOPT` and others for good.
- Fixed: a damaged file in the cache, for example after a full disk, is compiled again. It raised a `LoadError` until someone deleted it.
- Fixed: `rescue RLSL::Error` catches `RLSL::UniformValueError` too. It is still a kind of `ArgumentError`.
- Fixed: `z, w = 0, 1` with a float `z` gives WGSL that compiles, also when a helper or an array has the whole numbers.
- Fixed: C code with a comment inside a call, such as `sinf(x /* angle */)`, is translated to GLSL and MSL. It raised `Unbalanced delimiter`.
- Fixed: constants and `$variables` that are calculated in the shader, such as `EDGE = u.time * 0.5` or `POINTS = [frag_coord.x, 1.0]`, compile on every target. C refused arrays of them, and WebGL all of them.
- Fixed: a second `$gain = 1.0` is an error with its line. The C compiler refused it, and inside of a condition it changed nothing.
- Changed: a constant of the helpers that comes from a uniform is an error with its line instead of one of the C compiler.
- Changed: a whole number that needs more than 32 bits is an error. The C code cut it off, and the other targets did not compile.

## 1.7.0 - 2026-12-28

- Fixed: errors in the first line of a block name the right column.
- Changed: compiled shaders that were not used for 30 days are deleted from `~/.cache/rlsl` when a new one is compiled. The folder grew with every change to a shader.
- Changed: constants with thousands of numbers or vectors, such as the triangles of a mesh, are translated in about a tenth of the time, and with less memory.
- Added: `fbm(p, octaves)` adds up layers of noise for clouds, smoke, or marble, the same on every target.
- Added: `RLSL.to_glsl_functions` returns the GLSL of a shader without a main function, to use it in a WebGL page or on Shadertoy.
- Changed: arrays in GLSL are written as `float[](0.25, 0.5)`, which WebGL accepts too. The braces did not compile there.
- Changed: the error for a helper without a signature shows the `define` line to write, with the names of its parameters.
- Added: RBS signatures.

## 1.6.0 - 2026-12-26

- Added: `voronoi(p)` divides the plane or space into irregular cells. It gives the distances to the two nearest points and a random value for the cell, the same on every target.

## 1.5.0 - 2026-12-26

- Added: `hsv(hue, saturation, value)` gives a color as a `vec3` on every target.

## 1.4.0 - 2026-12-25

- Fixed: two Metal shaders that take turns in one window draw with their own code. Both drew with the one that was compiled last.
- Fixed: WGSL for conditions such as `a && b || c` has the parentheses that it needs. Browsers rejected the shader.
- Added: `render_metal(..., present: false)` draws without showing the result, for passes that only `Metaco.read_pixels` reads.

## 1.3.0 - 2026-12-25

- Added: blocks of loops accept `it` and `_1`, as in `3.times { total += it }`. Both failed with a `NoMethodError` from inside RLSL.
- Changed: errors for `even?`, `odd?`, `modulo`, `fdiv`, `Math.hypot`, and `case ... in` say what to write instead.

## 1.2.0 - 2026-12-25

- Added: `noise(p)` gives smooth random values for a `vec2`, `vec3`, or float, the same on every target. A `noise` declared in `functions` still takes precedence.
- Added: `textureSize(u.photo)` gives the width and height of a texture as a `vec2` on every target.
- Changed: errors for Ruby that shaders cannot run say what to write instead, for example for strings, `puts`, `rand`, `map`, `Vector`, lambdas, a missing return value, and integers that become floats.
- Fixed: an unknown constant, a variable that is not set on every path, and splitting a vector as in `x, y = frag_coord` are reported with their line instead of as a C compiler error or as invalid shader source.
- Fixed: GLSL and WGSL report a number used as a condition, as in `if u.time`, instead of generating invalid source. C and MSL still accept it, where 0 is false.
- Fixed: a multiple assignment may set variables for the first time in every branch of a conditional.
- Fixed: more mistakes are reported with their line instead of by the C, GLSL, WGSL, or Metal compiler: an unknown `$global`, vectors of different sizes in `dot`, `distance`, `reflect`, and `refract`, calculating with arrays, conditions, textures, or `u` itself, a literal index outside of a vector or matrix, and helpers that are empty, defined twice, or call themselves.
- Fixed: a variable may have the name of a texture that the shader reads, as in `photo = texture(u.photo, uv)`, on GLSL, WGSL, and MSL, and the name of any uniform when a conditional sets it.
- Fixed: negating a negative number, as in `x - --0.5`, no longer generates a decrement that C, GLSL, WGSL, and MSL reject.
- Fixed: native shaders accept uniforms named `width`, `height`, or `buffer`, which failed to compile.
- Fixed: a helper may return values of different types, as in `[distance, color]`, which failed with "Array elements have incompatible types", and may use Ruby's `return distance, color`. `a, b = 0.5, vec2(1.0)` works too.
- Changed: shaders with large tables of constants, such as the triangles of a mesh, are translated about twice as fast.
- Added: shaders can be written in IRB, and in code from `eval` after `RubyVM.keep_script_lines = true`. They raised `SourceNotAvailable`.

## 1.1.0 - 2026-12-24

- Fixed: cached native shaders are rebuilt after switching Ruby versions instead of failing with an incompatible library error.
- Fixed: native shaders accept more than 12 uniforms.
- Fixed: variables, helpers, and uniforms may use names that a target reserves (`half`, `sample`, `target`, `length`) or that its standard library defines (`random`, `index`, `round`).
- Fixed: helper names that are not valid identifiers, such as `inside?`, are rejected when they are declared.
- Fixed: parenthesized conditional expressions such as `(a > b ? 1.0 : 0.0) * c` and `elsif` chains used as values no longer generate invalid code.
- Added: conditional expressions work on WGSL. One that calls a helper must be the whole value of an assignment or a return, as in `x = a > b ? f(a) : g(b)`.
- Fixed: helpers may call functions and read constants defined below them on C, GLSL, and MSL.
- Fixed: constants declared in helpers or fragments are valid on GLSL and MSL, may be computed (`normalize(...)`, `COLOR * 0.5`), and `vec3(0.5)` constants fill every component on C and MSL.
- Added: math and range built-ins (`sin`, `fract`, `max`, `clamp`, `mix`, and so on) accept vectors on every target, including the scalar mixes GLSL allows, such as `max(color, 0.0)`.
- Fixed: `abs`, `sign`, `min`, `max`, and `clamp` keep integers on C and MSL, so `abs(i) % 3` and `values[clamp(i, 0, 1)]` compile.
- Fixed: `%` accepts vectors, and built-ins may be called as methods with arguments, as in `x.clamp(0.0, 1.0)`.
- Fixed: `mat2(0.5)` is valid on WGSL, and `inverse` and `.stpq` components are valid on WGSL and MSL. Matrix constructor arguments that only GLSL accepts are rejected on the other targets.
- Fixed: `==` and `!=` compare whole vectors on every target.
- Fixed: a fragment that does not return a `vec3` reports the type it returns and its location instead of a compiler error.
- Added: `next` in loops, the `**` operator, and assignment to components of a local vector (`p.x = 0.5`, `p.xz *= rotation`).
- Changed: errors in `fragment_source` and `helpers_source` include the parser's message.
- Fixed: assigning to anything other than local variables in a multiple assignment is rejected instead of generating invalid code.
- Fixed: integer `%` with a negative operand gives the same result on GLSL as on the other targets.
- Changed: each build analyzes a shader once, which makes `RLSL.define` with a cached shader about 2.5 times faster.
- Added: matrices (`mat2`, `mat3`, `mat4`, `transpose`, `determinant`, `inverse`, and their operators) and vector indexing on C.
- Fixed: indexing a matrix gives its column vector instead of a float, and dividing or negating a matrix is valid on WGSL and MSL.
- Fixed: matrix operations and indices with incompatible types are rejected with a clear error.
- Added: native shaders render on every CPU core on Linux, as they already did on macOS. C helpers must not depend on mutable static state.
- Added: `round`, `trunc`, `saturate`, `radians`, `degrees`, `inversesqrt`, `exp2`, `log2`, `sinh`, `cosh`, and `tanh`.
- Added: conversions with `int(x)`, `x.to_i`, `float(i)`, and `i.to_f`, and built-ins called as methods without arguments, as in `p.length`.
- Fixed: `reflect` and `refract` accept `vec2` and `vec4` on C, and `vec3(v4)` and `vec2(v3)` are valid on C, WGSL, and MSL.
- Added: `until`, `loop do`, `(a..b).each`, and `case`/`when` with values and ranges.
- Fixed: variables that only the later branches of an `if`/`elsif` chain assign are declared.
- Added: chained assignments, such as `r = g = b = 0.5`. Assignments in any other value are rejected instead of generating invalid code.
- Added: `sampler2D` uniforms and the texture functions work in native shaders. Pass an object with `width`, `height`, and RGBA `bytes`, such as a `Tessel::Image`, as the uniform's value.
- Added: matrix uniforms in native and Metal shaders, as an array of the elements by column.
- Added: the integer operators `&`, `|`, `^`, `~`, `<<`, and `>>`. Integer arithmetic wraps to 32 bits in native shaders too, and literals such as `0xffffffff` give the bits of a 32-bit integer.
- Fixed: helpers may read uniforms (`u.time`) and textures in native and Metal shaders, as they already could on GLSL and WGSL. `frag_coord` and `resolution` in a helper are rejected with a clear error.
- Fixed: nested arrays are rejected with a clear error instead of generating invalid code.
- Added: assignment to elements of local arrays and vectors (`values[i] = x`, `points[i].x += 1.0`), `Array.new(size, value)`, `array.length`, `array.each`, and `array.each_with_index`.
- Fixed: native shaders no longer read memory outside of an array when an index is out of range. They use the nearest element. A literal index outside of the array is rejected.
- Fixed: copying an array or assigning it again is rejected with a clear error instead of generating invalid code.
- Changed: `require "rlsl"` loads metaco only when `Metaco` or a Metal shader is used. Programs that render on the CPU or generate source start sooner.
- Fixed: `_` as a variable or block parameter is valid on WGSL.
- Added: `Math.sqrt(x)` and the other `Math` functions that RLSL has, and `min` and `max` of an array literal, as in `[a, b, c].max`.
- Changed: errors about unknown functions, variables, components, and uniforms suggest the closest name or `u.name` for a uniform. Unsupported syntax is named as in Ruby, such as `instance variable read`.
- Fixed: `vec2`, `vec3`, and `vec4` with too few components, or with components that WGSL and MSL do not accept, are rejected with a clear error on every target instead of generating invalid code. Only C rejected them before.
- Changed: Prism 2 is accepted as well as Prism 1.

## 1.0.1 - 2026-09-25

- Support Metal texture bindings and report invalid shader types or targets earlier.

## 1.0.0 - 2026-04-05

- Breaking: custom translator and emitter integrations now require explicit target `PROFILE` definitions; the old stateful Prism transpiler API and compatibility aliases have been removed.
- Added: the Ruby shader DSL now supports ternary expressions, compound local assignments, and fragment transpilation that can reference globals/constants defined in Ruby helpers.
- Added: `functions` now supports validated signatures via `define`, plus shorthand declarations for `int`, `bool`, `mat2`, `mat3`, `mat4`, and `sampler2D`.
- Changed: compiled shaders and Metal shaders now validate and normalize uniform values at runtime, with clearer errors for missing uniforms and invalid scalar/vector/bool inputs.
- Fixed: integer type inference for custom function calls is preserved, and block source extraction is more reliable for assigned `if` expressions and modifier forms.
- Fixed: native extension installation and unsupported-target errors are more reliable.

## 0.1.1 - 2026-01-04

- Make metaco an optional runtime dependency and document its installation.

## 0.1.0 - 2026-01-04

- Initial release.
