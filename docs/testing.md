# Run the tests

Use the native SDL versions listed under [Build from source](../README.md#build-from-source) or
later. Dune builds the OCaml dependencies from `dune.lock`. The tests passed on Linux with OCaml
5.5.2 and Dune 3.25.0.

## Run the main suite

From the repository root, build the packages and run the native and bytecode tests:

```sh
dune build @install
dune runtest
```

The tests use SDL's dummy video and audio drivers. They need no display, speakers, or microphone.
The core tests need SDL's virtual joystick support, not a physical gamepad. The image tests need
GIF, PNG, and JPEG support in SDL3_image. The mixer tests need WAV support in SDL3_mixer.

Run `dune runtest --force test/core` to test viewport, clip, and scale changes with the software
renderer. These tests read captures from a window, surface, and texture target. They compare the
size and colors, test clipping and ownership, and convert points and events. The tests send all
three renderer reset and loss events through the queue with known timestamps and IDs. They do not
force a real device failure.

The core tests also cover mouse state, focus events, and cursor cleanup. They check failure paths
for capture and system cursors on the dummy driver. Test actual capture and desktop coordinates with
a windowing driver.

The core tests check base and preference paths. On Linux they create save directories in a private
temporary directory. They check that a timed wait returns on timeout and wakes for an event from
another OCaml thread. They also check window size limits and rumble on a virtual gamepad. They read
startup audio device events and send removal events through the queue. These cases do not need
physical devices. The dummy driver cannot show window icons or change the user-resizable setting.
The tests expect an error for both calls. Use a driver with desktop support to test these actions
and exclusive fullscreen.

Run `dune runtest --force test/surface` to test image copies, transforms, and palette swaps. The
native and bytecode tests also check pixel row copies, lock cleanup, and upload of an atlas made
from indexed sprites. A scaled indexed copy must skip only the key index, even if another index has
the same color. The tests need no window or add-on.

Run `dune runtest --force test/timer` to test precise delays and bounded deadline polling in native
code and bytecode. The tests cover invalid arguments, expired deadlines, and deadlines outside the
spin limit. They check short waits on the main domain and a worker domain without starting SDL.
They do not set an upper limit on time lost to scheduling.

Run `dune runtest --force test/image_data` to test BMP loads on worker domains. The tests compare
pixels from files and memory buffers. They test a shutdown attempt during a load, cleanup after a
failed load, and texture upload on the main thread. They need no window or add-on.

Run `dune runtest --force test/ttf` to test reusable text in native and bytecode. The tests check
style changes in drawn pixels, kerning, fallback font lifetimes, edits, and bounds across wrapped
lines. If SDL_ttf uses HarfBuzz, they also check a ligature and right-to-left layout. Without
HarfBuzz, they check that unsupported directions and scripts return errors. The core tests cover
text input area changes and clipboard text on the dummy driver, not a system input method.

Run `dune runtest --force test/mixer` to test stereo panning and distance with known WAV samples.
The tests also cover tag gain, pause and resume, fades at two input rates, and group assignment.
They move a middle track out of a group and destroy its neighbor. They also read stop notices from
memory mixes and from SDL's dummy audio thread.

## Build the API documentation

Use Dune to build `odoc`, the API documentation tool. Add the tool's directory to `PATH` for the API
documentation build:

```sh
dune tools install odoc
PATH="$(dirname "$(dune tools which odoc)"):$PATH" dune build @doc
```

## Run the resource lifecycle tests

QCheck generates sequences of operations on a context, a memory stream, and a software rendering
chain. The test tracks which handles must be open. It checks that closing a parent too early and
using a closed handle raise `Invalid_argument`. It also tests repeated cleanup, failed BMP loads,
and texture locks whose callbacks raise exceptions.

Dune builds QCheck from the lock directory for the main suite. QCheck is a test dependency, not a
dependency of the installed bindings. To run only this test, use:

```sh
dune runtest --force test/lifecycle
```

If the test fails, QCheck prints the random seed and tries to shorten the failing sequence.  To
replay a run, use the same QCheck version and replace `31415` with the printed seed:

```sh
SDL_VIDEO_DRIVER=dummy dune exec ./test/lifecycle/lifecycle_test.exe -- --seed 31415
```

Add `--long` after the seed to run 3,000 cases instead of 300.

## Run the C stub tests with sanitizers

AddressSanitizer (ASan) detects invalid memory access. UndefinedBehaviorSanitizer (UBSan) detects
operations that C does not define, such as an invalid bit shift. The `sanitize` profile adds both
checks to the C stubs without changing the normal build.

Use a C compiler that supports both sanitizers. This profile passed on Linux x86-64 with GCC 14 and
Clang 19. From the repository root, run:

```sh
ASAN_OPTIONS=detect_leaks=0 UBSAN_OPTIONS=print_stacktrace=1 \
  dune runtest --profile sanitize --build-dir _build-sanitize --force
```

Use a relative directory name for a custom build directory when package management is enabled.  If
you only have SDL3, add `--only-packages=sdl3`. Do not use `-p sdl3` here. It selects the release
profile and disables Dune package management.

The profile links both sanitizer libraries into native and bytecode tests. It does not add checks to
the installed SDL libraries or the OCaml runtime. The command disables leak detection because the
stock OCaml runtime leaves some allocations at exit. Invalid memory access still fails the test. Use
the normal build to install the bindings.

## Test sprite batches on another renderer

The main suite tests sprite batches with the software renderer. To test another SDL renderer, set
`SDL_RENDER_DRIVER` and run `dune build --force @runtest-sprite-batch`. The tests read pixels from a
texture to check regions, transforms, and draw order. If your Linux system supports offscreen
OpenGL, run:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=opengl dune build --force @runtest-sprite-batch
```

## Test 2D geometry on another renderer

The main suite tests 2D geometry with the software renderer. The tests read pixels to check color
gradients, texture coordinates, blending, and draw order. If your Linux system supports offscreen
OpenGL, run:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=opengl dune build --force @runtest-geometry
```

Set `SDL_RENDER_DRIVER` to another supported renderer to test it instead. The command runs both
native and bytecode tests.

## Test texture operations on another renderer

Run `dune runtest --force test/texture` to test the software renderer. These tests use
`Renderer.read_pixels` to read a texture target. They cover tint, rotation pivots, affine copies,
partial tiles, and nine-slice panels. They also check that software rejects unsupported blend
modes. On OpenGL, OpenGL ES 2, and the `gpu` and `vulkan` renderers, they test the reported texture
limit on both axes.

To test drawing and custom blending with offscreen OpenGL on Linux, run:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_RENDER_DRIVER=opengl dune build --force @runtest-texture
```

Both commands run native and bytecode tests.

## Run GPU tests

Run `dune build --force @runtest-gpu` from the repository root on a system with a working SDL GPU
driver. On Linux with offscreen Vulkan support, set `SDL_VIDEO_DRIVER=offscreen` to run without a
display.

The drawing tests use SPIR-V, a shader format that Vulkan accepts. They skip drawing on devices that
do not accept SPIR-V. The tests read pixels to check blending, write masks, viewports, and clips.
They also check mip uploads, copies, scaled blits, and sampling a texture in a later pass. They
reject attempts to sample the current target or to use a pipeline with a different format. They
check separate vertex and instance buffers and per-axis sampler addressing. They sample between
generated mip levels to check filtering during zoom-out.

Multiple color target tests clear four textures in one pass. They also check distinct shader
outputs, blending, write masks, and matching mip sizes. The tests reject duplicate targets,
pipelines with the wrong format order, and attempts to sample any active color target. They verify
that depth and stencil tests affect both outputs.

The depth tests draw overlapping triangles in both orders and check that the nearer one wins.  They
also check loading stored depth, disabling writes, and drawing an overlay with the test off.  The
tests reject targets with the wrong size or device. They also reject release during a pass.  A
window test replaces a target that does not match the acquired image size.

The stencil tests check that masked writes leave color unchanged and that stored masks work in a
later pass. They check the stencil operation on depth failure and load depth separately. A window
test draws with stencil after replacing a target of the wrong size. With multisampling, the tests
check partial coverage along the mask edge and depth ordering inside it. They also submit a masked
resolve directly to a window.

The multisample tests read back partially covered pixels along a resolved triangle edge. They also
resolve overlapping triangles with depth and reject incompatible pipelines or resolve textures.
Window tests submit direct resolves, with and without depth. They replace targets with the wrong
size or color format and check that the window stays claimed until submission. These tests need a
supported sample count. The depth cases also need a matching depth format.

Mipmap tests also read back generated levels without shaders. They check that generation keeps level
zero unchanged, filters sRGB colors, and replaces the smaller levels after a partial upload.  They
reject unsupported texture shapes and generation during a pass.

The GPU renderer tests use supplied and renderer-owned devices. They draw with extra texture
bindings and compare pixels before and after a uniform change. They also check queued draws after a
state change, state destruction, and resource release. The tests use both a window and a windowless
texture target.

The compute tests chain dispatches in one command buffer. They use GPU-written workgroup counts at a
nonzero offset and check the result bytes. They also copy part of the result to a vertex buffer and
check that the bytes outside the copy stay unchanged. Graphics storage tests draw from a
compute-written buffer without a copy. They check vertex and fragment slots alongside samplers,
indexed drawing, and the use of a closed buffer. Compute image tests fill a texture from a storage
buffer, read the texture in a second dispatch with uploaded counts, then sample the pixels in a
draw. They reject attempts to read and write the same image in one dispatch.

The transfer tests use the public `Gpu` API in native code and bytecode. They do not need shaders.
Upload tests cover packed and padded rectangles, partial mip updates, and cancellation. They compare
pixels outside each update, and test the bounds of the written bytes. Readback tests cover partial
buffer and mip downloads, pitches, byte offsets, and waits. They also check that bytes outside the
copied rows stay unchanged and that the bigarray outlives the download buffer.

The repository includes compiled shaders, so the tests do not need a shader compiler. If you edit
the [test shaders](../test/gpu/shaders), rebuild the compiled files from the repository root:

```sh
for shader in test/gpu/shaders/*.vert test/gpu/shaders/*.frag test/gpu/shaders/*.comp; do
  glslangValidator -V --target-env vulkan1.0 -g0 "$shader" -o "$shader.spv"
done
```

The Aurora Tunnel example has a [separate short
test](../examples/aurora_tunnel/README.md#run-a-short-test).  The [Rift Observatory
test](../examples/rift_observatory/README.md#test-and-capture) checks both modes and the indirect
workload offscreen. The [Music Player tests](../examples/music_player/README.md#run-the-tests) also
include a GPU test.

## Test GPU text

Use `dune build --force @runtest-gpu-text` with a working SDL GPU driver and SDL_ttf with SDF
support. On Linux with offscreen Vulkan, set `SDL_VIDEO_DRIVER=offscreen`. The alias runs both
native code and bytecode.

The tests check atlas size, triangle order, borrowing, and cleanup. They compare pixels for alpha
and SDF glyphs and for solid underline geometry. They test reads recorded before a borrow ends.
Pixel tests need SPIR-V. If Noto Color Emoji is installed, set `OSDL_TEST_COLOR_FONT` to the path of
`NotoColorEmoji.ttf` with the 109-pixel bitmap size to also draw a color glyph.

If you edit the [GPU text shaders](../test/gpu_text/shaders), rebuild them with the same
`glslangValidator` flags as for the GPU tests.
