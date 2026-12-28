<h1 align="center">RLSL</h1>

<p align="center">Ruby Like Shading Language — write shaders in Ruby and transpile them to GPU and CPU targets.</p>

<p align="center">
  <a href="https://rubygems.org/gems/rlsl"><img src="https://badge.fury.io/rb/rlsl.svg" alt="Gem Version"></a>
  <a href="https://rubygems.org/gems/rlsl"><img src="https://img.shields.io/gem/dt/rlsl?label=downloads" alt="Downloads"></a>
  <a href="https://www.ruby-lang.org/"><img src="https://img.shields.io/badge/ruby-%3E%3D3.1-CC342D?logo=ruby&amp;logoColor=white" alt="Ruby Version"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-750014.svg" alt="License"></a>
</p>

[Features](#features) · [Installation](#installation) · [Usage](#usage) · [Texture Resources](#texture-resources) · [Supported Types](#supported-types)

***

RLSL is a Ruby DSL for shader authoring with type inference and target-specific code generation. Its C target supports CPU rendering.

## Features

- Write shaders using Ruby syntax
- Transpile to multiple targets:
  - GLSL (OpenGL Shading Language)
  - WGSL (WebGPU Shading Language)
  - MSL (Metal Shading Language)
  - C (for CPU-based rendering)
- Type inference for shader variables
- Support for common shader operations (vec2, vec3, vec4, etc.)

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'rlsl'
```

And then execute:

```bash
$ bundle install
```

Or install it yourself as:

```bash
$ gem install rlsl
```

### Requirements

- Ruby >= 3.1.0
- [Prism](https://github.com/ruby/prism) >= 1.0.0 (for Ruby parsing)
- A working Ruby C-extension toolchain for `RLSL.define` (`make` is selected from Ruby's `RbConfig`). Compiled shaders are kept in `~/.cache/rlsl`, or in `$XDG_CACHE_HOME/rlsl`, until nobody used them for 30 days. Without permission to write there, they last as long as the process.

The test matrix covers supported Ruby releases on Ubuntu, macOS, and Windows, and runs a dedicated compatibility job against the declared Prism 1.0.0 lower bound. Metal runtime execution is macOS-only. GLSL, WGSL, and MSL source generation is platform-independent.

### Optional: Metal Shader Execution (macOS only)

To run Metal shaders natively, install the [metaco](https://github.com/rbgfx/metaco) gem separately:

```bash
$ gem install metaco
```

Or add to your Gemfile:

```ruby
gem "metaco", platforms: :ruby, install_if: -> { RUBY_PLATFORM.include?("darwin") }
```

MSL code generation (`RLSL.to_msl` or `RLSL.define_metal`) works without metaco. The gem is only required when calling `render_metal` at runtime.

## Usage

### Basic Example

```ruby
require 'rlsl'

# Generate GLSL shader
glsl_code = RLSL.to_glsl(:my_shader) do
  uniforms do
    float :time
  end

  fragment do |frag_coord, resolution, u|
    # Normalize coordinates
    uv = frag_coord / resolution

    # Create color based on position and time
    r = sin(u.time + uv.x * 6.28) * 0.5 + 0.5
    g = sin(u.time + uv.y * 6.28) * 0.5 + 0.5
    b = sin(u.time) * 0.5 + 0.5

    vec3(r, g, b)
  end
end

puts glsl_code
```

### Generate WGSL (WebGPU)

```ruby
wgsl_code = RLSL.to_wgsl(:my_shader) do
  uniforms do
    float :time
    vec2 :mouse
  end

  fragment do |frag_coord, resolution, u|
    uv = frag_coord / resolution.y
    color = vec3(uv.x, uv.y, sin(u.time) * 0.5 + 0.5)
    color
  end
end
```

### Use the shader in another GLSL program

`RLSL.to_glsl` writes a compute shader. `RLSL.to_glsl_functions` returns only the functions, for example for a fragment shader in WebGL 2. Set the global variable `u`, and call `shader_fragment`:

```ruby
functions = RLSL.to_glsl_functions(:waves) do
  uniforms { float :time }

  fragment do |frag_coord, resolution, u|
    vec3(sin(frag_coord.x / resolution.x * 20.0 + u.time) * 0.5 + 0.5)
  end
end

webgl = <<~GLSL
  #version 300 es
  precision highp float;
  uniform vec2 size;
  uniform float seconds;
  out vec4 color;
  #{functions}
  void main() {
    u = ShaderUniforms(size, seconds);
    color = vec4(shader_fragment(gl_FragCoord.xy - 0.5, size), 1.0);
  }
GLSL
```

The fields of `ShaderUniforms` are the resolution and then the uniforms in their order. Textures become `uniform sampler2D` declarations. `textures: { photo: "iChannel0" }` reads a sampler that the program already has.

### Generate MSL (Metal)

```ruby
msl_code = RLSL.to_msl(:my_shader) do
  uniforms do
    float :time
  end

  fragment do |frag_coord, resolution, u|
    vec3(1.0, 0.0, 0.0)
  end
end
```

`RLSL.to_glsl`, `RLSL.to_wgsl`, and `RLSL.to_msl` return source strings. `RLSL.define` compiles the C target for CPU rendering, which uses every core on macOS and Linux, while `RLSL.define_metal` returns an `RLSL::MSL::Shader` for optional Metal execution.

### Using Helper Functions

```ruby
RLSL.to_glsl(:complex_shader) do
  uniforms do
    float :time
  end

  functions do
    define :noise, returns: :float, params: { p: :vec2 }
    define :get_color, returns: :vec3, params: { uv: :vec2, t: :float }
  end

  helpers(:ruby) do
    def noise(p)
      sin(p.x * 12.9898 + p.y * 78.233) * 43758.5453
    end

    def get_color(uv, t)
      vec3(uv.x, uv.y, sin(t) * 0.5 + 0.5)
    end
  end

  fragment do |frag_coord, resolution, u|
    uv = frag_coord / resolution
    get_color(uv, u.time)
  end
end
```

Every Ruby helper function needs a complete declaration in `functions`; parameter names and order must match the Ruby method definition. This prevents unknown parameters from silently becoming floats.

A helper can return several values. Declare their types as an array, and assign the values to variables:

```ruby
functions do
  define :scene, returns: %i[float vec3], params: { p: :vec3 }
end

helpers(:ruby) do
  def scene(p)
    ball = length(p) - 0.5
    ground = p.y + 0.5
    return ball, vec3(0.9, 0.3, 0.2) if ball < ground
    [ground, vec3(0.6, 0.6, 0.5)]
  end
end

fragment do |frag_coord, resolution, u|
  distance, color = scene(vec3(frag_coord / resolution, u.time))
  color / (1.0 + distance)
end
```

Helpers read uniforms through `u`, as in `u.time`, whatever the fragment calls that parameter. `frag_coord` and `resolution` exist only in the fragment, so pass them to a helper that needs them.

### Fragment Parameters and Explicit Source

Fragment parameters are positional. The first parameter is the fragment coordinate (`vec2`), the second is the resolution (`vec2`), and the third is the uniform object. Their Ruby names may be changed; generated target code uses the canonical names `frag_coord`, `resolution`, and `u`. A fragment returns a `vec3` color.

Ruby-mode blocks are captured from their source file when `fragment` or `helpers` is declared. They must come from a readable file, and multiple shader blocks must not start on the same source line. Code from IRB works too. Other code created by `eval` works after `RubyVM.keep_script_lines = true`, and code from `ruby -e` does not work. Once declared, later edits to the file do not change the captured shader source.

For generated code and REPL use, provide the Ruby source explicitly with `fragment_source` or `helpers_source`:

```ruby
builder = RLSL::ShaderBuilder.new(:generated_shader)
builder.fragment_source <<~RUBY
  |coordinate, size, uniforms|
  uv = coordinate / size
  vec3(uv.x, uv.y, uniforms.time)
RUBY
```

A block with parameters is automatically treated as Ruby shader code. A no-argument block defaults to legacy C-source mode; use `fragment(:ruby) { vec3(1.0, 0.0, 0.0) }` to select Ruby mode explicitly. Raw helper or fragment source can be selected with `helpers(:c)` and `fragment(:c)`.

WGSL generation supports Ruby shader source only. Legacy C snippets can still be translated to C, GLSL, and MSL, but `to_wgsl` rejects them because C declarations and function syntax cannot be converted into valid WGSL by identifier rewriting alone.

Use `builder.uniform_types` to inspect declared uniform types. The block form of `uniforms` remains the declaration API.

Uniform names must be ASCII identifiers and may not use the RLSL-reserved names `resolution`, `frag_coord`, or `u`. Duplicate uniform declarations are rejected. The generated GLSL uniform block uses `std140` at binding 1.

### Texture Resources

Declare a texture with a `sampler2D` uniform, and read it with `texture`, `texture2D`, or `textureLod` in Ruby shader code. `textureSize(u.photo)` gives its width and height as a `vec2`, for example to read the neighbor of a pixel or to keep the proportions of the image:

```ruby
fragment do |frag_coord, resolution, u|
  size = textureSize(u.photo)
  scale = min(resolution.x / size.x, resolution.y / size.y)
  uv = (frag_coord + 0.5 - resolution * 0.5) / (size * scale) + 0.5
  inside = uv == clamp(uv, 0.0, 1.0)
  edge = texture(u.photo, uv + vec2(1.0 / size.x, 0.0)).rgb - texture(u.photo, uv).rgb
  inside ? abs(edge) : vec3(0.0)
end
```

On the GPU targets, textures are not fields in the uniform buffer:

- GLSL reserves binding 0 for output and binding 1 for the uniform block; textures begin at binding 2.
- WGSL uses group 0 bindings 0 and 1 for the uniform buffer and output. Each texture/sampler pair then uses bindings 2/3, 4/5, and so on.
- MSL uses texture 0 for output, texture 1 onward for sampled textures, and buffer 0 for uniforms. The generated shader uses an internal linear sampler.

For CPU rendering, pass an image as the uniform's value. An image is any object
with `width`, `height`, and RGBA `bytes`, such as a
[Tessel](https://github.com/rbgfx/tessel) image:

```ruby
require "tessel"

shader = RLSL.define(:textured) do
  uniforms { sampler2D :albedo }

  fragment do |frag_coord, resolution, u|
    texture(u.albedo, frag_coord / resolution).rgb
  end
end

width, height = 640, 360
pixels = "\0".b * (width * height * 4) # BGRA
shader.render(pixels, width, height, albedo: Tessel.read("albedo.png"))
```

The CPU renderer filters and clamps as the generated Metal sampler does, and it
has no mipmaps, so `textureLod` ignores its level.

Metal runtime rendering accepts a `textures:` hash keyed by sampler name and
binds each texture in declaration order:

```ruby
shader.render_metal(handle, width, height, uniforms, textures: { albedo: texture })
```

With `present: false`, the window keeps what it shows, and only `Metaco.read_pixels`
sees the result. Use it for the passes before the visible one.

Texture-enabled source can also be emitted with `to_glsl`, `to_wgsl`, or
`to_msl` and bound by the host application.

## Supported Types

- `bool` - Boolean (conditional logic)
- `int` - Integer (loop counters, array indices)
- `float` - Scalar floating point
- `vec2` - 2D vector
- `vec3` - 3D vector
- `vec4` - 4D vector
- `mat4` - 4x4 matrix (MVP transformations)
- `mat3` - 3x3 matrix (normal transformations)
- `mat2` - 2x2 matrix (2D texture coordinate transformations)
- `sampler2D` - 2D texture sampler

Every type can be a uniform on the CPU and Metal. Pass a vector as an array of its components, and a matrix as an array of its elements by column.

## Supported Syntax

- Local variables, multiple and chained assignment, and compound assignment (`x += 1.0`)
- Components, swizzles, and indices (`p.x`, `p.xy`, `color.rgb`, `p[i]`, `matrix[column][row]`), and assignment to components of a local vector (`p.x = 0.5`, `p.xz *= rotation`)
- Arrays of a fixed size (see [Arrays](#arrays))
- `if`, `elsif`, `else`, `unless`, modifier conditions, and conditional expressions. On WGSL, a conditional expression that calls a helper must be the whole value of an assignment or a return.
- `case` with values and ranges, as in `when 1, 2` and `when 0.0...0.5`
- `n.times`, `(0...n).each`, `array.each`, `array.each_with_index`, `for i in 0...n`, `while`, `until`, and `loop do`, with `break` and `next`. A block can use `it` or `_1` instead of a parameter
- `+`, `-`, `*`, `/`, `%`, and `**`. Dividing integers gives a float, and so does `**`. A negative base needs an integer exponent, as in `x ** 2`. `%` floors floats as Ruby does, but truncates integers, so `-7 % 3` is `-1`.
- `&`, `|`, `^`, `~`, `<<`, and `>>` on integers, as in `n ^= n << 13`
- Comparison (`==`, `<`, and so on) and logical operators (`&&`, `||`, `!`)

### Arrays

An array literal or `Array.new(size, value)` creates an array of one type. Its
elements can be read and assigned, also through a computed index. This median
filter sorts the neighbors of each pixel:

```ruby
median = RLSL.define(:median) do
  uniforms { sampler2D :photo }

  fragment do |frag_coord, resolution, u|
    values = Array.new(9, vec3(0.0))
    values.length.times do |i|
      offset = vec2(i % 3 - 1, floor(i / 3) - 1.0)
      values[i] = texture(u.photo, (frag_coord + 0.5 + offset) / resolution).rgb
    end
    5.times do |i|
      (i + 1...9).each do |j|
        lower = min(values[i], values[j])
        values[j] = max(values[i], values[j])
        values[i] = lower
      end
    end
    values[4]
  end
end
```

`array.each { |x| ... }` and `array.each_with_index { |x, i| ... }` visit the
elements. The size is fixed: create an array once, outside of a conditional, and
do not assign it to another variable. An index must be inside the array. Native
shaders use the nearest element otherwise, and the GPU targets do not define the
result.

### Integers and Bits

Integers have 32 bits on every target, and arithmetic wraps around as it does in GLSL. That is what integer hashes and bitmap patterns need:

```ruby
RLSL.to_glsl(:grain) do
  functions do
    define :hash, returns: :float, params: { x: :int, y: :int }
  end

  helpers(:ruby) do
    def hash(x, y)
      n = x + y * 113
      n = (n << 13) ^ n
      n = n * (n * n * 15731 + 789221) + 1376312589
      float(n & 0x7fffffff) / 2147483647.0
    end
  end

  fragment do |frag_coord, resolution, u|
    vec3(hash(int(frag_coord.x), int(frag_coord.y)))
  end
end
```

`>>` keeps the sign, as it does in Ruby. Mask the result where a GLSL shader shifts a `uint`: `(n >> 28) & 15`. A shift count must be from 0 to 31.

## Built-in Functions

RLSL supports common shader functions:

- Math: `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `atan2`, `sqrt`, `pow`, `exp`, `log`, `exp2`, `log2`, `inversesqrt`, `sinh`, `cosh`, `tanh`, `radians`, `degrees`, `abs`, `sign`, `floor`, `ceil`, `round`, `trunc`, `fract`, `mod`
- Range: `min`, `max`, `clamp`, `saturate`, `mix`, `step`, `smoothstep`
- Noise: `noise`, `fbm` (see [Noise](#noise)), `voronoi` (see [Cells](#cells))
- Color: `hsv` (see [Colors by hue](#colors-by-hue))
- Vector: `normalize`, `length`, `distance`, `dot`, `cross`, `reflect`, `refract`
- Matrix: `mat2`, `mat3`, `mat4`, `transpose`, `determinant`, `inverse`

Math and range functions accept floats or vectors, and apply to each component of a vector. As in GLSL, some arguments may be a float next to a vector:

```ruby
max(color, 0.0)
clamp(color, 0.0, 1.0)
mod(position, 2.0)
mix(a, b, 0.5)
step(0.5, uv)
smoothstep(0.0, 1.0, uv)
```

`round` takes the even neighbor of a half on every target, so `round(2.5)` is `2.0`. Built-ins may also be called as methods, as in `p.length` and `x.clamp(0.0, 1.0)`.

Ruby's spelling works too: `Math.sqrt(x)` is `sqrt(x)`, and `[a, b, c].min` and `[a, b, c].max` of an array literal compare its elements.

`int(x)` and `x.to_i` drop the fraction, and `float(i)` and `i.to_f` make a float. Both also accept a `bool`, as in `float(x > 0.5)`. Integers next to floats and in float arguments are converted for you.

A matrix takes one scalar for its diagonal, all of its elements by column, or its column vectors. Matrices support `+`, `-`, and `*` with matrices, `*` with vectors, and `*` and `/` with scalars.

### Noise

`noise(p)` gives smooth random values from 0 to 1 for a position, which is a `vec2`, a `vec3`, or a float. The values change once per unit, so multiply the position for finer noise.

`fbm(p, octaves)` adds up layers of noise for clouds, smoke, marble, or mountains. Each layer is twice as fine and half as strong as the one before it, and the sum stays between 0 and 1. The position is a `vec2` or a `vec3`. More layers show finer details and take longer. Use the time as the third coordinate to let the clouds change:

```ruby
fragment do |frag_coord, resolution, u|
  p = frag_coord / resolution.y * 4.0
  clouds = fbm(vec3(p, u.time * 0.2), 5)
  mix(vec3(0.2, 0.45, 0.85), vec3(1.0), smoothstep(0.35, 0.7, clouds))
end
```

Whole numbers give an unrelated random value for each cell: `noise(frag_coord)` is grain, and `noise(floor(p))` colors tiles. The values are the same on every target. If a shader declares its own `noise` or `fbm` in `functions`, it uses that one.

### Cells

`voronoi(p)` divides the plane or space into irregular cells, for stones, scales, cracks, or cobbles. There is one cell per unit on average. For a `vec2` or a `vec3`, it gives a `vec3` with the distance to the nearest point, the distance to the second nearest one, and a random value from 0 to 1 for the cell. The difference between the distances is 0 on the border of two cells:

```ruby
fragment do |frag_coord, resolution, u|
  cell = voronoi(frag_coord / resolution.y * 8.0)
  hsv(cell.z, 0.6, 0.9) * smoothstep(0.02, 0.08, cell.y - cell.x)
end
```

Pass `vec3(p, u.time)` to let the cells move. This compares 27 points in place of 9, so it is slower. If a shader declares its own `voronoi` in `functions`, it uses that one.

### Colors by hue

`hsv(hue, saturation, value)` gives a color as a `vec3`. All three go from 0 to 1, and a hue beyond that goes around again, so a growing hue runs through the rainbow:

```ruby
fragment do |frag_coord, resolution, u|
  p = frag_coord / resolution - 0.5
  hsv(atan2(p.y, p.x) / TAU + u.time * 0.1, length(p) * 2.0, 1.0)
end
```

A shader that declares its own `hsv` in `functions` uses that one.

## Constants

- `PI` - 3.14159265358979323846
- `TAU` - 6.28318530717958647692

Ruby-style `Math::PI` and `Math::TAU` are accepted as aliases in shader source.

## Development

After checking out the repo, run `bundle install` to install dependencies. Then run `rake verify` for lint and tests.

```bash
$ bundle install
$ rake verify
```

For a quick local coverage summary, run `COVERAGE=1 rake test`. Set `COVERAGE_MIN=85` to enforce a minimum percentage. Target compiler integration tests use `glslangValidator`, Naga's `naga` CLI, and `xcrun metal` when those tools are installed; CI requires the GLSL and WGSL validators.

## Contributing

Bug reports and pull requests are welcome at [rbgfx/rlsl](https://github.com/rbgfx/rlsl).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
