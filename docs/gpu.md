# GPU drawing

Use [`Sdl3.Gpu`](../src/core/sdl3.mli) to draw to a window or a texture. Start SDL with
`[Sdl3.Video]`. A shader is a program that runs on the GPU. Pass the shader formats your program can
supply to `Gpu.create_device`. To draw to a window, give the device control of it with
`Gpu.claim_window`.

## Submit a frame

`Gpu.clear_and_present` clears a window image to one color and submits it for display. If it returns
`false`, SDL had no image available. Do not attach a `Renderer` to a claimed window. Call
`Gpu.release_window` before destroying the device or window.

A command buffer holds GPU work before submission. Open one with `Gpu.acquire_command_buffer`.  Use
`Gpu.begin_swapchain_render_pass` to acquire and clear a window image. If it returns `None`, no
image is available and you can call `Gpu.cancel_command_buffer`. If it returns a pass, call
`Gpu.end_render_pass` and then `Gpu.submit_command_buffer`. You cannot cancel after acquiring an
image.

A fence signals when submitted GPU work finishes. Use `Gpu.submit_and_acquire_fence` to get a fence
at submission. Call `Gpu.wait_fence` to wait for completion. Release the fence with
`Gpu.release_fence` when you no longer need it.

## Create shaders and a pipeline

A uniform block holds values that stay constant for a draw. A sampler tells the shader how to read
pixels from an image.

Use `Gpu.create_shader` to load vertex and fragment code. Declare how many uniform blocks and
texture-sampler pairs each shader uses. Both counts default to zero. Use `Gpu.Storage.create_shader`
if your shader [reads storage buffers](#read-storage-while-drawing).

A graphics pipeline pairs the shaders with the drawing state. Use `Gpu.create_graphics_pipeline` to
select a target format without a window claim. `Gpu.create_swapchain_pipeline` selects the claim's
current format instead. Use either pipeline with targets on the same device that have that
format. Release the shader handles after you create the pipeline.

## Blend colors in a pipeline

Blending combines the pixel from the fragment shader with the pixel already in the target. If you
omit `~blend`, each draw replaces the target values. These settings do not control window
transparency.

Use `Gpu.Blend.straight_alpha` when the shader outputs RGB without scaling it by alpha. If the
shader already scales RGB by alpha, use `Gpu.Blend.premultiplied_alpha` instead. For other effects,
use `Gpu.Blend.additive`, `Gpu.Blend.modulate`, or `Gpu.Blend.multiply`. Those three presets keep
the target alpha unchanged.

A write mask selects the channels a draw can change. This pipeline blends RGB and keeps the alpha
already in the target:

```ocaml
let pipeline =
  let open Sdl3.Gpu in
  create_swapchain_pipeline ~blend:Blend.straight_alpha
    ~color_write_mask:[ Red; Green; Blue ] claim ~vertex ~fragment
    ~primitive:Triangle_list
```

If you omit `~color_write_mask`, draws can write all four channels. An empty list prevents all color
writes. The mask works with or without blending. The mask does not affect clears.

For custom blending, pass a `Gpu.Blend.t` record with two `Blend_mode.equation` values. In each
channel, the equation scales the source and destination by their factors and then applies the
operation. `Minimum` and `Maximum` compare the unscaled values. In the alpha equation, a color
factor uses the corresponding alpha. For example, this blend adds RGB without scaling by alpha and
keeps the destination alpha:

```ocaml
let blend : Sdl3.Gpu.Blend.t =
  { color = { src = One; dst = One; op = Sum };
    alpha = { src = Zero; dst = One; op = Sum } }
```

## Upload and draw geometry

A vertex buffer holds the points and other data for a shape. An index buffer holds the order in
which to draw those points. Use `Gpu.write_upload_buffer` to copy a bigarray into a reusable upload
buffer. Buffer sizes, copy offsets, and copy lengths must be multiples of four bytes.

Call `Gpu.begin_copy_pass` to group transfers in the command buffer. Record each transfer with
`Gpu.upload_to_buffer`. Call `Gpu.end_copy_pass` before you start a render pass.

If the vertex shader reads vertex data, pass `~vertex_layout` when you create the pipeline. In each
pass, call `Gpu.bind_graphics_pipeline` before drawing. Bind the vertex buffer after you bind the
pipeline. Call `Gpu.draw_primitives` to draw without an index buffer. For indexed drawing, bind the
index buffer and call `Gpu.draw_indexed_primitives`.

An instance is one copy of the geometry in a draw. Use `~vertex_layouts` instead of `~vertex_layout`
to split attributes across buffers or to supply data per instance. This layout reads a position from
each vertex and an offset from each instance:

```ocaml
let layouts : Sdl3.Gpu.vertex_buffer_layout list =
  [ { input_rate = Per_vertex;
      layout = { stride = 8; attributes = [ { location = 0; format = Float32x2; offset = 0 } ] } };
    { input_rate = Per_instance;
      layout = { stride = 8; attributes = [ { location = 1; format = Float32x2; offset = 0 } ] } } ]

let draw_instances pass ~positions ~offsets ~count =
  let open Sdl3.Gpu in
  bind_vertex_buffers pass [| (positions, 0); (offsets, 0) |];
  draw_primitives ~instances:count pass ~vertices:3
```

The list order sets the buffer slots, starting at zero. Use `Gpu.bind_vertex_buffer ~slot` to
replace one slot. Both binding calls take byte offsets. Use a unique attribute location across all
slots. For indexed draws, each index must fit in every per-vertex buffer.

## Run a compute shader

A compute shader runs on the GPU without drawing pixels. It runs in workgroups, each with the local
thread dimensions declared by the shader. Use `Gpu.Compute.create_buffer` for GPU storage that a
shader can read or write. Pack its data in SDL's `std140` layout.

Load compiled code with `Gpu.Compute.create_pipeline`. Supply the shader's local thread size and the
number of read-only buffers, read-write buffers, and uniform blocks it declares. For SPIR-V, use
sets 0, 1, and 2 for these three groups. The [storage test shader](../test/gpu/shaders/storage.comp)
shows the layout of one buffer in each group.

`Gpu.Compute.dispatch` records one pass. It takes all the declared buffer bindings in slot order.
End any open pass before dispatching. To run dependent work, record another dispatch after the
first. The second can read the first one's output without a wait on the CPU.

This function records a dispatch, then copies the whole result into a vertex buffer. Pass
initialized input and a uniform block that matches the shader. The shader must keep its accesses
within the storage buffers.

```ocaml
let compute_vertices commands pipeline ~src ~output ~vertices ~uniforms ~groups ~size =
  let open Sdl3.Gpu in
  Compute.push_uniform_data commands ~slot:0 uniforms;
  Compute.dispatch commands pipeline ~reads:[| src |]
    ~writes:[| Compute.{ buffer = output; cycle = false } |] ~groups;
  let pass = begin_copy_pass commands in
  Fun.protect
    ~finally:(fun () -> end_copy_pass pass)
    (fun () -> copy_buffer pass ~src:output ~dst:vertices ~size)
```

Draw with the vertex buffer in a later pass. To read results on the CPU, use the same download and
fence calls as for other buffers. Release the compute pipeline with `Gpu.Compute.release_pipeline`
and the storage buffers with `Gpu.release_buffer` before you destroy the device.

The functions above use storage buffers. Use `Gpu.Compute.Images` if the shader also needs
textures. Both APIs can also [dispatch from a GPU buffer](#dispatch-from-a-gpu-buffer).

## Dispatch from a GPU buffer

In an indirect dispatch, the GPU reads the workgroup counts from a buffer. Allocate it with
`Gpu.Compute.create_indirect_buffer`. Upload the counts or write them in an earlier compute pass
through `Gpu.Compute.indirect_as_storage`.

Each command starts with three native-endian unsigned 32-bit counts in X, Y, Z order. A shader can
write an `std140` `uvec4`, with the counts in its first three components. Allocate 16 bytes for such
a record. Pass its byte offset to `dispatch_indirect`, or omit the offset to start at zero.  The
offset must be a multiple of four. Keep every count in `[1, 65535]`. The binding checks that the
command fits the buffer, but does not read its values.

Use a writer pipeline with one local thread, one write slot, and no other bindings. This function
records the write, then runs the work pipeline with its own storage bindings:

```ocaml
let dispatch_from_gpu commands ~writer ~work ~args ~reads ~writes =
  let open Sdl3.Gpu in
  Compute.dispatch commands writer ~reads:[||]
    ~writes:[| Compute.{ buffer = Compute.indirect_as_storage args; cycle = false } |]
    ~groups:(1, 1, 1);
  Compute.dispatch_indirect commands work ~reads ~writes ~args
```

The final dispatch reads the argument buffer without a CPU wait. Do not also bind that buffer as
storage in the same dispatch. For a pipeline with images, use `Gpu.Compute.Images.dispatch_indirect`
and supply its image bindings. Release the argument buffer with `Gpu.release_buffer`.

## Run compute on textures

A storage image is a texture that a compute shader reads or writes. Use `Gpu.Compute.Images.create`
to allocate a 2D image. Choose a usage with `supports_format`:

- `Storage` supports reads and writes in separate compute passes.
- `Sampled_output` supports writes in compute and sampling in a later graphics pass.

SDL does not let a texture combine storage reads and sampling. To compute in stages, write a
`Storage` image first. Read that image in the next dispatch and write a `Sampled_output` image.
Keep the images distinct within each dispatch.

Declare the image counts when you create the pipeline. Use `readonly image2D` or `writeonly image2D`
for the corresponding slots in GLSL. The [transform
shader](../test/gpu/shaders/image_transform.comp) uses one image of each kind. This function records
that dispatch and returns the output's texture view:

```ocaml
let transform_image commands pipeline ~source ~output ~groups =
  let open Sdl3.Gpu.Compute.Images in
  dispatch commands pipeline ~read_images:[| source |]
    ~write_images:[| write output |] ~reads:[||] ~writes:[||] ~groups;
  as_texture output
```

Pass a `Sampled_output` image if the next draw needs to sample it. Use `Gpu.bind_samplers` in the
later pass. No buffer copy or CPU readback is needed. Release both image views with one call to
`Gpu.release_texture` on the texture view. This API uses one mip level and does not support in-place
image reads and writes or compute samplers.

## Read storage while drawing

Use `Gpu.Storage.create_buffer` if a vertex or fragment shader needs to read a buffer. A compute
shader can write the same buffer through `Gpu.Storage.as_compute`. This uses the same GPU storage
without a copy. Pack the data in `std140` layout for both shaders.

Load the vertex or fragment code with `Gpu.Storage.create_shader`. Declare its read-only storage
buffer count. With SPIR-V, put the storage buffers after the samplers, in set 0 for the vertex
shader or set 2 for the fragment shader. The [vertex](../test/gpu/shaders/storage.vert) and
[fragment](../test/gpu/shaders/storage.frag) test shaders show both sets.

Record the compute dispatch before the draw. If you use separate command buffers, submit the compute
buffer first. Use `Storage.bind_buffers` with `~stage:Vertex` or `~stage:Fragment`. This example
uses one vertex storage buffer and no other draw bindings:

```ocaml
let compute_into_storage commands pipeline ~input ~shared ~uniforms ~groups =
  let open Sdl3.Gpu in
  Compute.push_uniform_data commands ~slot:0 uniforms;
  Compute.dispatch commands pipeline ~reads:[| input |]
    ~writes:[| Compute.{ buffer = Storage.as_compute shared; cycle = false } |]
    ~groups

let draw_from_storage pass pipeline shared =
  let open Sdl3.Gpu in
  bind_graphics_pipeline pass pipeline;
  Storage.bind_buffers pass ~stage:Vertex [| shared |];
  draw_primitives pass ~vertices:3
```

Rebind the storage slots after you change pipelines. Release the shared buffer with
`Gpu.release_buffer`. Releasing either view closes both. Storage reads use direct `Gpu` passes, not
custom `Renderer` states. Use `Gpu.copy_buffer` if your draw needs a vertex or index buffer instead
of storage bindings.

## Set uniforms and bind textures

Use `Gpu.push_uniform_data` to copy a uniform block to a vertex or fragment slot. Pack the bytes in
the `std140` layout that SDL requires. You can push the data before or during a render pass. The
command buffer keeps it until you replace it in the same slot and stage. After a blit, push fragment
slot zero again if the next pipeline uses it.

Use `Gpu.create_sampled_texture` to allocate a 2D image that a shader can read. Write four bytes per
pixel in red, green, blue, alpha order. Use `Gpu.upload_to_texture` in a copy pass to copy the
pixels from an upload buffer. You can also [update a rectangle](#update-part-of-a-texture).  Use
`Gpu.create_sampler` to choose nearest or linear filtering within one level.

Address modes tell the GPU what to sample outside the texture. The default is `Clamp_to_edge`.  Use
`~address_u:Repeat` to repeat along the horizontal axis. Use `Mirrored_repeat` to reverse every
other repeat. Set `~address_v` for the vertical axis. The W axis does not affect 2D textures.

After you bind the pipeline, use `Gpu.bind_samplers` to set the texture and sampler for each slot.
Before you draw, set all slots that the shaders declare. Release textures with `Gpu.release_texture`
and samplers with `Gpu.release_sampler` before you destroy the device. For examples of uniforms,
texture uploads, and indexed drawing, see the [GPU test](../test/gpu/gpu_test.ml).

## Update part of a texture

An atlas stores several images in one texture. Use `Gpu.upload_to_texture ~rect` to replace one
rectangle without changing the rest of the atlas. The rectangle uses pixels in the selected mip
level. Initialize any pixels that a draw can sample, including those outside the rectangle.

This function stages tightly packed RGBA pixels and records one upload. Pass a live copy pass and an
upload buffer large enough for the patch:

```ocaml
let update_atlas pass ~staging ~atlas ~x ~y ~w ~h pixels =
  let open Sdl3 in
  let rect = Rect.make ~x ~y ~w ~h in
  Gpu.write_upload_buffer staging pixels;
  Gpu.upload_to_texture ~rect pass ~src:staging ~dst:atlas
```

If the pixels come from a larger image in the upload buffer, pass `~src_offset` and `~pitch`.  The
offset points to the first source pixel in bytes. The pitch is the byte distance between source
rows. For RGBA, a source rectangle at `(sx, sy)` starts at `sy * pitch + sx * 4`. The written bytes
must cover the last copied pixel, not the padding after it.

Reuse the same upload buffer for later patches. You can also stage several patches at different byte
offsets and record their uploads in one copy pass. End the pass before drawing. Use cycling only if
the upload replaces a whole texture with one mip level. A partial update must keep the storage that
holds the old pixels.

Packed rows use the direct upload path. SDL 3.4.20 ignores source pitch on Metal and cannot use some
padded layouts safely on Direct3D 12. The binding repacks rows in those cases. On Direct3D 12, a
512-byte aligned offset and a pitch equal to the row size rounded up to 256 bytes avoid
realignment. Include the final padding if you use that layout.

## Draw to a texture

A color target is an image that the GPU draws into. Use `Gpu.create_texture` with `Color_target` for
drawing only. If a later pass needs to read the image in a shader, use `Sampled_color_target`.  Use
`Gpu.supports_texture_format` to test whether your device supports a format for that use.

This example records a render pass with a pipeline for the texture's format. Pass a `draw` function
that binds the resources your shaders need and issues the draw calls.

```ocaml
let make_target device ~w ~h =
  Sdl3.Gpu.(create_texture device ~format:Rgba8_unorm ~usage:Sampled_color_target ~w ~h)

let make_pipeline device target ~vertex ~fragment =
  let open Sdl3.Gpu in
  create_graphics_pipeline device ~format:(texture_format target)
    ~vertex ~fragment ~primitive:Triangle_list

let record_offscreen commands ~target ~pipeline draw =
  let open Sdl3.Gpu in
  let pass = begin_render_pass commands ~target ~load:(Clear (Sdl3.Color.rgb 0 0 0)) in
  Fun.protect ~finally:(fun () -> end_render_pass pass) (fun () ->
      bind_graphics_pipeline pass pipeline;
      draw pass)
```

Use `Clear` to set all pixels in the target before drawing. Use `Load` to keep pixels from earlier
GPU work. Use `Dont_care` if the old pixels do not matter. Pass `~store:Discard` if no later work
reads the result. Do not read from an uninitialized or discarded image.

A viewport maps drawing coordinates to a rectangle. A scissor clips drawing to a rectangle.
`Gpu.set_viewport` and `Gpu.set_scissor` use target pixels. They each start at the full target and
reset to it with `None`. Neither affects the pass's clear. Use `Gpu.render_pass_size` to get the
actual target size, including for a window image.

End the pass before you use its target in a later pass or release it. Do not bind the same texture
as both target and sampler in one pass. To display the result, sample the texture during a window
pass. You can record both passes in one command buffer and submit them together. The binding allows
one open render pass per device.

## Draw to several color targets

A color attachment is a texture that receives one output from the fragment shader. Use
`Gpu.Color_targets` to write up to four attachments in one offscreen pass. Each output can store
something different, such as surface color and surface direction for a later lighting pass.

List the formats and textures in shader location order. For SPIR-V, declare the outputs with
`layout(location = 0)`, `layout(location = 1)`, and so on. The first texture receives location 0.
Give each output its own `~blend` or `~color_write_mask` if it needs different settings.

```ocaml
let two_output_pipeline device ~vertex ~fragment =
  let open Sdl3.Gpu in
  Color_targets.create_graphics_pipeline device ~vertex ~fragment
    ~outputs:Color_targets.[ output Rgba8_unorm; output Rgba16_float ]
    ~primitive:Triangle_list

let draw_to_two_textures commands ~first ~second ~pipeline draw =
  let open Sdl3.Gpu in
  let load = Clear (Sdl3.Color.rgb 0 0 0) in
  let pass =
    Color_targets.begin_render_pass commands
      ~targets:Color_targets.[ target first ~load; target second ~load ]
  in
  Fun.protect
    ~finally:(fun () -> end_render_pass pass)
    (fun () ->
      bind_graphics_pipeline pass pipeline;
      draw pass)
```

Create distinct textures with `Color_target` or `Sampled_color_target` usage. The selected levels
must have the same size. Set each target's load and store options separately. End the pass before
releasing any target or sampling it, even at another level.

If you need depth, pass `Color_targets.depth_state` when you make the pipeline and
`Color_targets.depth_target` when you start the pass. Use `stencil_state` and `stencil_target` for a
combined depth and stencil target. Its size must match the color levels. These passes are
single-sample and draw to textures only. To display an output, sample it in a later window pass.

## Draw with depth

A depth target stores one depth value for each pixel. A depth test compares a new value to the
stored one. With the default test, `Less`, nearer triangles obscure farther ones regardless of draw
order. The shader still supplies positions. With a perspective projection, send depths from 0 at the
near plane to 1 at the far plane after division by `w`.

Use `Gpu.Depth.create_target` to allocate a target on the drawing device. `D16_unorm` works on all
SDL GPU drivers. For `D24_unorm` or `D32_float`, call `Gpu.Depth.supports_format` first. Pass that
same format as `~depth_format` to `Gpu.Depth.create_graphics_pipeline` or
`Gpu.Depth.create_swapchain_pipeline`.

For an offscreen draw, use `Gpu.Depth.begin_render_pass`. The depth target must match the size of
the selected color level. By default, the pass clears depth to `1.` and discards it at the end. If a
later pass needs those values, pass `~depth_store:Store` in the first pass and `~depth_load:Load` in
the next. Do not load depth that you did not store.

For window drawing, start with a target the size from `Window.size_in_pixels`. Reuse it across
frames. This function records one frame and returns `Some (w, h)` if SDL gives it an image of a
different size:

```ocaml
let draw_window device claim ~depth ~pipeline draw =
  let open Sdl3.Gpu in
  let commands = acquire_command_buffer device in
  Fun.protect ~finally:(fun () -> cancel_command_buffer commands) (fun () ->
      match Depth.begin_swapchain_render_pass commands claim
              ~clear:(Sdl3.Color.rgb 0 0 0) ~depth with
      | No_image -> None
      | Resize_depth (w, h) -> Some (w, h)
      | Pass pass ->
          Fun.protect
            ~finally:(fun () ->
              end_render_pass pass;
              submit_command_buffer commands)
            (fun () ->
              bind_graphics_pipeline pass pipeline;
              draw commands pass);
          None)
```

On `Resize_depth`, the call cleared the window image and submitted the command buffer. Release the
old target and make one of the reported size before the next frame. If only the size changed, keep
the pipeline. End each pass before releasing its target. Release the target before the device.

Pass `~write:false` to test depth without changing the stored values. For a 2D overlay after the
scene, create a pipeline with `~test:Disabled` and the same depth format. Draw it last in the same
pass. This pipeline neither tests nor writes depth. Existing color-only passes and the 2D renderer
do not need depth targets. A `Gpu.Depth.target` has one sample per pixel and cannot be sampled.

## Mask draws with stencil

A stencil buffer stores one byte per pixel. A stencil test compares that byte with a reference
value. Use it to keep a later draw inside a shape, even if the shape is not a rectangle.

Use `Gpu.Stencil.supports_format` to choose `D24_unorm_s8_uint` or `D32_float_s8_uint`. Create a
`Gpu.Stencil.target` with the color target's size. Both formats also hold depth. Depth and stencil
tests are off unless you enable them in the pipeline.

Make two pipelines with `Gpu.Stencil.create_graphics_pipeline` or
`Gpu.Stencil.create_swapchain_pipeline`. Use the same stencil format for both. Set
`~stencil:write_mask` and `~color_write_mask:[]` on the first pipeline. It marks pixels without
changing their color. Set `~stencil:test_mask` on the second pipeline. It draws only where the
stored value matches the reference and leaves the mask unchanged.

```ocaml
let write_mask =
  let open Sdl3.Gpu.Stencil in
  state (face ~pass:Replace Always)

let test_mask =
  let open Sdl3.Gpu.Stencil in
  state ~write_mask:0 (face Equal)

let draw_masked pass ~writer ~reader draw_shape draw_content =
  let open Sdl3.Gpu in
  Stencil.set_reference pass 1;
  bind_graphics_pipeline pass writer;
  draw_shape pass;
  bind_graphics_pipeline pass reader;
  draw_content pass
```

Start the pass with `Gpu.Stencil.begin_render_pass` for a texture, or
`Gpu.Stencil.begin_swapchain_render_pass` for a window. With the default clear, pixels outside the
marked shape stay at zero. If the window call returns `Resize_stencil (w, h)`, it clears the image
and submits the buffer. Make a target of the reported size before the next frame.

If you need the mask in a later pass, use `~stencil_store:Store`, then `~stencil_load:Load`. Use
`~depth_store` and `~depth_load` separately for depth. When several masks share a byte, use
`~compare_mask` to select the bits to test and `~write_mask` to select the bits to change. Use
`~depth_test:Gpu.Depth.Less` if the masked draw also needs depth testing.

End the pass before releasing the stencil target. `Gpu.Stencil.create_target` creates a
single-sample target.

### Smooth stencil edges

Use `Gpu.Stencil.Multisample` to smooth the edge of a stencil mask. Choose a sample count that both
the color and stencil formats support:

```ocaml
let mask_samples device ~format ~stencil_format =
  let open Sdl3.Gpu in
  List.find_opt
    (fun samples ->
      Multisample.supports_color_format device ~format ~samples
      && Stencil.Multisample.supports_format device ~format:stencil_format ~samples)
    Multisample.[ Four; Two; Eight ]
```

With that count, create the target and pipelines with `Gpu.Stencil.Multisample`. Use the same
stencil state and `Gpu.Stencil.set_reference` calls as in a single-sample pass. A pixel at the edge
of the mask can contain both marked and unmarked samples.

Use `Gpu.Stencil.Multisample.begin_render_pass` to resolve color into a texture. Use
`Gpu.Stencil.Multisample.begin_swapchain_render_pass` to resolve directly into a window image.  The
window [resize result](#resolve-directly-into-a-window) works the same way as for other multisample
passes.

The pass clears depth to `1.` and stencil to `0` unless you pass `~clear_depth` or `~clear_stencil`.
Only the resolved color stays available after the pass. If you need to save and load a stencil mask
across passes, use the single-sample API.

## Smooth triangle edges

Multisample anti-aliasing checks coverage at several points in each pixel. To resolve the draw, the
GPU combines those samples into one color per pixel.

Choose `Two`, `Four`, or `Eight` samples with `Gpu.Multisample.supports_color_format`. If you use
depth, also call `Gpu.Multisample.supports_depth_format` with the same count. If no count fits, use
a single-sample pass. `Gpu.Multisample.create_target` creates the color storage and, if you pass
`~depth_format`, a matching depth buffer. Use `Gpu.Multisample.create_graphics_pipeline` with that
target. The pipeline uses the target's formats and sample count.

For an offscreen pass, create a separate `Gpu.texture` with the same size and color format. Use
`Sampled_color_target` if a later shader reads it. This function clears the multisample target and
draws into it. Ending the pass resolves the result into level zero of `resolve`:

```ocaml
let draw_multisampled commands ~target ~resolve ~pipeline draw =
  let open Sdl3.Gpu in
  let pass =
    Multisample.begin_render_pass commands ~target ~resolve
      ~clear:(Sdl3.Color.rgb 0 0 0)
  in
  Fun.protect
    ~finally:(fun () -> end_render_pass pass)
    (fun () ->
      bind_graphics_pipeline pass pipeline;
      draw pass)
```

If the target has depth, the pass clears it to `1.` unless you pass `~clear_depth`. The pass keeps
only the resolved color. It does not keep multisample color or depth for the next pass. After the
pass ends, sample the resolve texture in a later pass or copy its pixels back to OCaml.

Keep both targets open until the offscreen pass ends. Release the multisample target with
`Gpu.Multisample.release_target` and the resolve texture with `Gpu.release_texture`.

### Resolve directly into a window

Use `Gpu.Multisample.begin_swapchain_render_pass` to display the result without a second draw pass.
Create a target with the color format from `Gpu.swapchain_format` and the size from
`Window.size_in_pixels`. Reuse the target across frames while the size and format match.

This function records and submits one frame. It returns the required size and format if the target
needs to change:

```ocaml
let draw_multisampled_window device claim ~target ~pipeline draw =
  let open Sdl3.Gpu in
  let commands = acquire_command_buffer device in
  Fun.protect ~finally:(fun () -> cancel_command_buffer commands) (fun () ->
      match Multisample.begin_swapchain_render_pass commands claim ~target
              ~clear:(Sdl3.Color.rgb 0 0 0) with
      | No_image -> None
      | Recreate_target { w; h; format } -> Some (w, h, format)
      | Pass pass ->
          Fun.protect
            ~finally:(fun () ->
              end_render_pass pass;
              submit_command_buffer commands)
            (fun () ->
              bind_graphics_pipeline pass pipeline;
              draw commands pass);
          None)
```

On `Recreate_target`, the binding clears the window image to the requested color and submits it.  Do
not submit the buffer again. Use the reported size and format for the next target. If the format
changes, check the sample count again and rebuild the pipeline. If only the size changes, reuse the
pipeline.

The window image cannot be sampled or read back. If you need either operation, resolve to an
offscreen texture instead. Existing single-sample passes and the 2D renderer do not change.

## Use smaller texture levels

A mip level is a smaller image in the same texture. Use `~mip_levels` when you create the texture.
Level zero has the original size. Each next level halves each dimension, down to one pixel per
axis. Use `Gpu.texture_size ~mip_level` to get its size. Before sampling levels, initialize them
with uploads, copies, render passes, or mipmap generation.

`Gpu.upload_to_texture ~mip_level` selects a level to upload. Without `~rect`, it replaces the whole
level. Align the byte offset to four bytes and to the pixel size. An upload does not change the
other levels. Use `Gpu.create_sampler ~max_mip_level` to let a shader read smaller levels.  If you
omit the limit, the sampler reads only level zero. By default, the sampler selects the nearest mip
level. Pass `~mipmap_filter:Linear` to blend between adjacent levels.

SDL 3.4.20 cannot render or blit a level when halving the base size to that level would give zero on
either axis. Uploads, copies, downloads, and sampling still work.

### Generate mipmaps for zooming

Smaller levels reduce flicker and jagged edges when a texture shrinks on screen. Allocate a texture
with `~usage:Sampled_color_target` and at least two levels. For example, a 256 × 256 texture can
have nine levels, from 256 × 256 down to 1 × 1.

Initialize all of level zero. If a render pass draws it, use `Store` and end the pass. Call
`Gpu.generate_mipmaps` outside a pass to filter level zero into all smaller levels. Each smaller
level replaces any pixels that were there before.

This example records a packed upload and generates the smaller levels in the same command buffer:

```ocaml
let record_mipmapped_upload commands ~upload ~texture =
  let open Sdl3.Gpu in
  let pass = begin_copy_pass commands in
  Fun.protect ~finally:(fun () -> end_copy_pass pass) (fun () ->
      upload_to_texture pass ~src:upload ~dst:texture);
  generate_mipmaps commands texture

let zoom_sampler device texture =
  let open Sdl3.Gpu in
  create_sampler ~max_mip_level:(texture_mip_levels texture - 1)
    ~mipmap_filter:Linear device ~filter:Linear
```

Bind a sampler that can read the smaller levels. You can draw later in the same command buffer
without waiting. If the shader uses ordinary texture sampling, the GPU chooses levels based on how
much the texture shrinks on screen. Regenerate the levels when level zero changes, not when the
camera moves. If you pushed fragment uniform slot zero before generation, push it again before a
draw that uses it.

On Vulkan and Direct3D 12, SDL 3.4.20 can calculate a zero-sized axis for the smallest levels of a
rectangular texture. Limit the allocated levels so that halving the shorter axis never reaches
zero. For example, use nine levels for a 512 × 256 texture and stop at 2 × 1.

Generation filters the whole image. If you use an atlas, leave padding between tiles and limit
sampling to levels where their colors do not mix.

## Copy or scale a texture region

Use `Gpu.texture_region` to select a rectangle and a level on each texture. If you omit both, it
selects all of level zero. For a copy or blit, use two distinct textures from the same device.

Call `Gpu.copy_texture` in a copy pass. The rectangles must have equal sizes and use the same pixel
format. A copy does not scale or convert pixels.

For scaling or format conversion, call `Gpu.blit_texture` outside a pass. This call needs a sampled
source and a color target as the destination. Choose `~filter:Linear` to blend nearby pixels as you
resize. Use `~load:Load` to keep the pixels outside the destination rectangle. A blit cannot write
directly to a window image through this API.

Cycling lets SDL use separate storage when recorded work still uses a texture. Enable it only for a
whole one-level destination. For a render pass, use `Clear` or `Dont_care` with cycling. For a blit,
use `Dont_care` and cover the whole destination. If you cancel cycling work, initialize the texture
again before reading it.

## Draw text from a glyph atlas

An atlas is a texture that stores several glyphs. A glyph is the shape a font draws for text.
`Sdl3_ttf.Text_engine.create_gpu ttf device` creates an engine that builds these textures. Use the
existing `Text.create`, layout, and editing calls. Set `~atlas_size` to change the side of each
square atlas. The default is 1024 pixels. Each glyph needs one extra pixel for padding.

Prepare the text with `Text.gpu_draw_data` before you start a render pass. Use `Text.gpu_sequences`
to get batches of triangles in SDL_ttf's order. Each batch has packed `float32` positions and 32-bit
indices. Positions use pixels relative to the top left of the text, with Y up. Transform them in
your vertex shader. Set `Text_engine.set_gpu_winding` if you need the opposite triangle order. It
applies the next time you prepare the text.

For an `Atlas` batch, put the positions and UV pairs in two vertex buffers. UV pairs identify points
in the texture. Use a `Float32x2` attribute with stride 8 in each buffer. Bind the atlas texture
with a sampler. Use linear filtering for smoothly scaled text. A `Solid` batch has no texture or UV
pairs. Draw it with a pipeline that reads only the position buffer.

This function records uploads for one batch. Pass buffers large enough for the batch. For an atlas
batch, also pass a vertex buffer for the UV pairs:

```ocaml
let upload_text_batch commands staging ~positions ~indices ~uv_buffer
    (batch : Sdl3_ttf.Text.gpu_sequence) =
  let open Sdl3.Gpu in
  let pass = begin_copy_pass commands in
  Fun.protect ~finally:(fun () -> end_copy_pass pass) (fun () ->
      let upload dst data =
        write_upload_buffer staging data;
        upload_to_buffer pass ~src:staging ~dst ~size:(4 * Bigarray.Array1.dim data)
      in
      upload positions batch.positions;
      upload indices batch.indices;
      match batch.source with
      | Solid -> ()
      | Atlas { uv; _ } -> upload (Option.get uv_buffer) uv)
```

Use `Uint32` for the index buffer. Bind the buffers and pass the index count to
`Gpu.draw_indexed_primitives`. Use `Text.color` if the shader needs the color set with
`Text.set_color`.

Choose how the fragment shader reads each image:

- `Alpha`: Use alpha as coverage and supply the glyph color.
- `Color`: Keep the glyph RGB and alpha. Use premultiplied alpha blending for color glyphs.
- `Sdf`: Use alpha as a signed distance field. This records distance from the glyph edge.  Turn
  distance into coverage in your shader, for example with `smoothstep` around `0.5`.

Enable SDF with `Font.set_sdf font true` on a scalable font. On SDL_ttf 3.2.2, use separate text
objects for alpha and SDF glyphs. This also applies when you use fallback fonts.

Reuse the draw data while the text stays the same. The geometry buffers are copies. The atlas
textures are read-only borrows. Do not use them after `Text.release_gpu_draw_data`. Use
`Text.with_gpu_draw_data` to close the borrow if drawing raises an exception. Submit or cancel
commands that read an atlas before you rebuild text on that device. You do not need to wait for
submitted draws to finish. Close draw data before you edit or destroy the text. Close each text,
then its engine, before you close the GPU device.

See the [GPU text test](../test/gpu_text/gpu_text_test.ml) for drawing and shader setup.

## Read back GPU data

A download buffer holds data copied from the GPU. Create one with `Gpu.create_download_buffer`.
Record `Gpu.download_from_texture` or `Gpu.download_from_buffer` in a copy pass. Use
`Gpu.texture_region` to select a rectangle and a mip level. If you draw to the texture first, keep
the pixels with `Store` and end the render pass before the copy pass.

For a texture download, the pitch is the byte distance from one row to the next. It defaults to a
tightly packed row. If you pass `~pitch`, use a multiple of the pixel size. Allocate `dst_offset +
pitch * height` bytes, rounded up to a multiple of four. Align the offset to both four bytes and the
pixel size. On Direct3D 12, a 256-byte pitch alignment and a 512-byte offset alignment avoid an
extra copy. Buffer downloads take a size and two offsets, all in bytes and in multiples of four.

End the copy pass and submit the command buffer. Use `Gpu.wait_fence` on that submission's fence or
`Gpu.wait_idle` on the device. If you poll with `Gpu.fence_signaled`, still call `Gpu.wait_fence`
before reading. Some drivers finish the transfer during the wait. If submission or a wait fails,
discard the result.

`Gpu.read_download_buffer` copies the downloaded bytes into your bigarray without exposing driver
memory. It skips padding in the download buffer. Pass a separate `~pitch` or `~dst_offset` to lay
out the rows in the bigarray. Only the copied bytes change. Reuse a download buffer after a wait or
cancellation. Use a different buffer for each pending download. Recording a new download replaces
the previous result even if you cancel the new commands.

### Save a texture region

This function reads an initialized region of an `Rgba8_unorm` texture. It copies the pixels to a
surface and calls `save` before it destroys the surface.

```ocaml
let using release handle f =
  Fun.protect ~finally:(fun () -> release handle) (fun () -> f handle)

let save_region context device (src : Sdl3.Gpu.texture_region) save =
  let open Sdl3 in
  let open Gpu in
  if texture_format src.texture <> Rgba8_unorm then
    invalid_arg "Use an Rgba8_unorm texture";
  let { Rect.w; h; _ } = src.rect in
  let pitch = w * 4 in
  let size = pitch * h in
  let pixels = Bigarray.Array1.create Bigarray.int8_unsigned Bigarray.c_layout size in
  using release_download_buffer (create_download_buffer device ~size) (fun dst ->
      using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
          using end_copy_pass (begin_copy_pass commands) (fun pass ->
              download_from_texture pass ~src ~dst);
          using release_fence (submit_and_acquire_fence commands) wait_fence);
      read_download_buffer dst pixels);
  using Surface.destroy (Surface.create ~format:Rgba32 context ~w ~h) (fun surface ->
      Surface.with_lock surface (fun view -> Surface.Locked.copy_from view pixels ~pitch);
      save surface)
```

Pass a function that calls `Surface.save_bmp`, `Sdl3_image.save_png`, or `Sdl3_image.save_jpg` with
the surface and a file path. If the texture stores BGRA bytes, use a `Bgra32` surface.  For other
formats, draw or blit into an 8-bit RGBA color target before capture. The download itself does not
convert pixels. It reads owned textures, not window images.

## Aurora Tunnel

The [Aurora Tunnel example](../examples/aurora_tunnel/README.md) draws a twisting tunnel of light
with one indexed draw per frame.

## Rift Observatory

The [Rift Observatory example](../examples/rift_observatory/README.md) combines compute images,
indirect dispatch, and shared storage in a 3D scene. Its two modes demonstrate multisampled
stencil and multiple color targets separately.
