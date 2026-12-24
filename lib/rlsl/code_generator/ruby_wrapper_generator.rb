# frozen_string_literal: true

module RLSL
  class CodeGenerator
    class RubyWrapperGenerator
      VECTOR_CONSTRUCTORS = {
        2 => "vec2_new",
        3 => "vec3_new",
        4 => "vec4_new"
      }.freeze

      def initialize(context)
        @context = context
      end

      def generate
        <<~C
          static void render_scanline(uint8_t *pixels, int width, int height, int y, vec2 resolution, Uniforms uniforms) {
            int flipped_y = height - 1 - y;
            for (int x = 0; x < width; x++) {
              vec2 frag_coord = vec2_new((float)x, (float)flipped_y);
              vec3 color = shader_#{@context.name}(frag_coord, resolution, uniforms);
              size_t idx = ((size_t)y * (size_t)width + (size_t)x) * 4;
              // Output as BGRA (macOS native format)
              pixels[idx] = (uint8_t)(clamp_f(color.z, 0.0f, 1.0f) * 255.0f);
              pixels[idx+1] = (uint8_t)(clamp_f(color.y, 0.0f, 1.0f) * 255.0f);
              pixels[idx+2] = (uint8_t)(clamp_f(color.x, 0.0f, 1.0f) * 255.0f);
              pixels[idx+3] = 255;
            }
          }

          typedef struct {
            uint8_t *pixels;
            int width;
            int height;
            vec2 resolution;
            Uniforms uniforms;
          } render_arguments;

          #ifdef __linux__
          #define RLSL_MAX_THREADS 64
          #define RLSL_SERIAL_NANOSECONDS 2000000

          typedef struct {
            render_arguments *arguments;
            size_t next_row;
          } render_queue;

          static void *render_queued_rows(void *opaque) {
            render_queue *queue = (render_queue *)opaque;
            render_arguments *arguments = queue->arguments;
            size_t y;
            while ((y = __atomic_fetch_add(&queue->next_row, 1, __ATOMIC_RELAXED)) < (size_t)arguments->height) {
              render_scanline(arguments->pixels, arguments->width, arguments->height, (int)y,
                              arguments->resolution, arguments->uniforms);
            }
            return NULL;
          }

          /* Starting threads costs more than rendering a small or simple image,
             so they only join once a render has proved to be slow. */
          static void render_rows(render_arguments *arguments) {
            struct timespec start, now;
            clock_gettime(CLOCK_MONOTONIC, &start);
            int y = 0;
            while (y < arguments->height) {
              render_scanline(arguments->pixels, arguments->width, arguments->height, y++,
                              arguments->resolution, arguments->uniforms);
              clock_gettime(CLOCK_MONOTONIC, &now);
              if ((now.tv_sec - start.tv_sec) * 1000000000LL + (now.tv_nsec - start.tv_nsec) > RLSL_SERIAL_NANOSECONDS) break;
            }

            render_queue queue = {arguments, (size_t)y};
            long limit = sysconf(_SC_NPROCESSORS_ONLN);
            if (limit > RLSL_MAX_THREADS) limit = RLSL_MAX_THREADS;
            if (limit > arguments->height - y) limit = arguments->height - y;

            /* Ruby handles signals on its own threads. */
            sigset_t all_signals, previous_signals;
            sigfillset(&all_signals);
            pthread_sigmask(SIG_SETMASK, &all_signals, &previous_signals);
            pthread_t workers[RLSL_MAX_THREADS];
            int worker_count = 0;
            while (worker_count < limit - 1 &&
                   pthread_create(&workers[worker_count], NULL, render_queued_rows, &queue) == 0) {
              worker_count++;
            }
            pthread_sigmask(SIG_SETMASK, &previous_signals, NULL);

            render_queued_rows(&queue);
            for (int i = 0; i < worker_count; i++) pthread_join(workers[i], NULL);
          }
          #endif

          static void *render_without_gvl(void *opaque) {
            render_arguments *arguments = (render_arguments *)opaque;

            #ifdef __APPLE__
            dispatch_apply(arguments->height, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t y) {
              render_scanline(arguments->pixels, arguments->width, arguments->height, (int)y,
                              arguments->resolution, arguments->uniforms);
            });
            #elif defined(__linux__)
            render_rows(arguments);
            #else
            for (int y = 0; y < arguments->height; y++) {
              render_scanline(arguments->pixels, arguments->width, arguments->height, y,
                              arguments->resolution, arguments->uniforms);
            }
            #endif

            return NULL;
          }

          static VALUE shader_#{@context.name}_render(int argc, VALUE *argv, VALUE self) {
            rb_check_arity(argc, #{@context.render_arity}, #{@context.render_arity});
            VALUE rb_buffer = argv[0];
            VALUE rb_width = argv[1];
            VALUE rb_height = argv[2];
            #{@context.uniform_arguments}
            long long requested_width = NUM2LL(rb_width);
            long long requested_height = NUM2LL(rb_height);
            if (requested_width <= 0 || requested_width > INT_MAX ||
                requested_height <= 0 || requested_height > INT_MAX) {
              rb_raise(rb_eArgError, "width and height must be positive integers no greater than INT_MAX");
            }

            size_t width_size = (size_t)requested_width;
            size_t height_size = (size_t)requested_height;
            if (height_size > SIZE_MAX / width_size || width_size * height_size > SIZE_MAX / 4) {
              rb_raise(rb_eRangeError, "render dimensions overflow the output buffer size");
            }

            size_t required_bytes = width_size * height_size * 4;
            int width = (int)requested_width;
            int height = (int)requested_height;
            vec2 resolution = vec2_new((float)width, (float)height);

            Uniforms uniforms;
            #{uniform_assignments}

            Check_Type(rb_buffer, T_STRING);
            rb_str_modify(rb_buffer);
            if ((size_t)RSTRING_LEN(rb_buffer) < required_bytes) {
              rb_raise(rb_eArgError, "pixel buffer is too small: need %zu bytes, got %ld",
                       required_bytes, RSTRING_LEN(rb_buffer));
            }
            uint8_t *pixels = (uint8_t *)RSTRING_PTR(rb_buffer);

            render_arguments arguments = {pixels, width, height, resolution, uniforms};
            rb_thread_call_without_gvl(render_without_gvl, &arguments, RUBY_UBF_IO, NULL);
            #{texture_guards}

            return Qnil;
          }
        C
      end

      private

      def uniform_assignments
        @context.uniform_entries.map do |uniform_name, spec|
          generate_uniform_assignment(uniform_name, spec)
        end.join("\n")
      end

      def generate_uniform_assignment(uniform_name, spec)
        case spec.wrapper_kind
        when :float
          "  uniforms.#{uniform_name} = (float)NUM2DBL(rb_uniform_#{uniform_name});"
        when :int
          "  uniforms.#{uniform_name} = NUM2INT(rb_uniform_#{uniform_name});"
        when :bool
          "  uniforms.#{uniform_name} = RTEST(rb_uniform_#{uniform_name}) ? 1 : 0;"
        when :vector
          generate_vector_uniform_assignment(uniform_name, spec.vector_size)
        when :matrix
          generate_matrix_uniform_assignment(uniform_name, spec.vector_size**2)
        when :texture
          generate_texture_uniform_assignment(uniform_name)
        else
          raise ArgumentError, "Unsupported compiled uniform type: #{spec.c_type}"
        end
      end

      def texture_guards
        @context.uniform_entries.filter_map do |uniform_name, spec|
          "RB_GC_GUARD(rb_bytes_#{uniform_name});" if spec.wrapper_kind == :texture
        end.join("\n")
      end

      def generate_matrix_uniform_assignment(uniform_name, element_count)
        <<~C.strip
          #{array_length_check(uniform_name, element_count, "elements")}
          for (int i = 0; i < #{element_count}; i++) {
            uniforms.#{uniform_name}.m[i] = (float)NUM2DBL(rb_ary_entry(rb_uniform_#{uniform_name}, i));
          }
        C
      end

      # The frozen copy shares the bytes of the image, and keeps them unchanged
      # while other Ruby threads run during the render.
      def generate_texture_uniform_assignment(uniform_name)
        <<~C.strip
          #{array_length_check(uniform_name, 3, "elements")}
          VALUE rb_bytes_#{uniform_name} = rb_ary_entry(rb_uniform_#{uniform_name}, 2);
          Check_Type(rb_bytes_#{uniform_name}, T_STRING);
          rb_bytes_#{uniform_name} = rb_str_new_frozen(rb_bytes_#{uniform_name});
          uniforms.#{uniform_name}.width = NUM2INT(rb_ary_entry(rb_uniform_#{uniform_name}, 0));
          uniforms.#{uniform_name}.height = NUM2INT(rb_ary_entry(rb_uniform_#{uniform_name}, 1));
          uniforms.#{uniform_name}.data = RSTRING_PTR(rb_bytes_#{uniform_name});
        C
      end

      def array_length_check(uniform_name, length, unit)
        <<~C.strip
          Check_Type(rb_uniform_#{uniform_name}, T_ARRAY);
          if (RARRAY_LEN(rb_uniform_#{uniform_name}) != #{length}) {
            rb_raise(rb_eArgError, "uniform #{uniform_name} must contain exactly #{length} #{unit}");
          }
        C
      end

      def generate_vector_uniform_assignment(uniform_name, vector_size)
        constructor = VECTOR_CONSTRUCTORS.fetch(vector_size)
        components = (0...vector_size).map do |index|
          "    (float)NUM2DBL(rb_ary_entry(rb_uniform_#{uniform_name}, #{index}))"
        end

        <<~C.strip
          #{array_length_check(uniform_name, vector_size, "components")}
          uniforms.#{uniform_name} = #{constructor}(
        #{components.join(",\n")}
          );
        C
      end
    end
  end
end
