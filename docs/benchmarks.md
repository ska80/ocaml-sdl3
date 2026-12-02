# Benchmarks

All eight workloads have runnable benchmarks.

## Workloads

| Benchmark | Workload |
| --- | --- |
| [`atlas_benchmark`](#atlas-benchmark) | 100,000 sprites with different atlas regions |
| [`tilemap_benchmark`](#tilemap-benchmark) | Large scrolling maps |
| [`isometric_benchmark`](#isometric-benchmark) | Sorted, overlapping transparent sprites |
| [`gpu_instancing_benchmark`](#gpu-instancing-benchmark) | 100,000 instanced sprites |
| [`lighting_benchmark`](#lighting-benchmark) | Multiple dynamic light sources |
| [`text_benchmark`](#text-benchmark) | Thousands of dynamic text objects |
| [`asset_streaming_benchmark`](#asset-streaming-benchmark) | Texture uploads during gameplay |
| [`resource_churn_benchmark`](#resource-churn-benchmark) | Repeated resource creation and destruction |

## Atlas benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/atlas_benchmark/atlas_benchmark.exe
```

The benchmark generates one texture atlas, a texture that holds many images. Each sprite uses its
own 8 × 8 pixel region. The benchmark uploads the atlas once and moves the sprites by a fixed step
each frame. It reuses one `Sprite_batch` without allocating an OCaml object for each sprite on every
frame. The default draws 100,000 sprites in a 1280 × 720 window. It measures 300 frames after 60
warm-up frames.

Use `--sprites`, `--width`, `--height`, `--warmup`, or `--frames` to change the workload. Use
`--driver` to select a renderer. If SDL supports offscreen Vulkan on your system, run a short check
without a display:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan \
  dune exec --profile release ./benchmarks/atlas_benchmark/atlas_benchmark.exe -- \
  --driver gpu --warmup 5 --frames 30
```

The program asks SDL to disable VSync. It reports the interval SDL returns. The CPU frame time
covers the scene update, draw recording, and `Renderer.present`. The report separates the present
call, which can include a driver wait. It excludes event polling from frame timing. `Esc` or a
window close ends the run and reports any frames it measured.

The allocation count includes the measurement loop. GC tracing counts stop-the-world pauses, when
the runtime stops running application code. The benchmark reads these events after the measured
frames. If the runtime overwrites events before they are read, it reports the pause measurements as
unavailable. Use `--no-gc-events` to skip tracing. If the working directory is read-only, set
`OCAML_RUNTIME_EVENTS_DIR` to a writable directory for the trace.

On Linux, peak resident process memory includes setup and warm-up. The report counts one binding
draw per frame. SDL can split or combine draws before they reach the GPU. GPU frame time, GPU
memory, and backend draw counts require a separate profiler and are not in this report.

Run `dune runtest benchmarks` for short software-renderer runs and tests of the measurement code.
These tests do not enforce any timing limits.

### Atlas results

Both offscreen runs drew 100,000 sprites at 1280 × 720. Each run measured 30 frames after five
warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml 5.5.2. Both runs
used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 74.067 / 89.201 / 120.623 ms | 21.046 / 46.444 / 51.424 ms |
| Scene update and draw recording, p50 / p95 / p99 | 4.787 / 6.644 / 7.475 ms | 4.857 / 6.516 / 7.276 ms |
| `Renderer.present` call, p50 / p95 / p99 | 69.373 / 83.549 / 114.377 ms | 16.479 / 40.738 / 46.092 ms |
| OCaml allocations | 3.2 bytes/frame | 3.2 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 321.0 MiB | 130.3 MiB |
| Binding draw calls | 1/frame | 1/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

Scene update and draw recording took about the same time in both runs. Most of the difference was in
`Renderer.present`, which includes driver work and waits. It does not measure GPU time.  The Vulkan
run used a software driver. These short runs do not rank the two backends in general.

### 2D results before and after depth support

Both native release builds drew 16,384 sprites at 640 × 360 without a depth target. On Linux with
SDL 3.4.22 and OCaml 5.5.2, each build ran five times per renderer. Each run measured 120 frames
after 30 warm-up frames. The table shows the median of each frame-time percentile across the runs.

| Renderer | Before: CPU p50 / p95 | After: CPU p50 / p95 |
| --- | ---: | ---: |
| Software, dummy video | 3.010 / 3.290 ms | 3.045 / 3.302 ms |
| SDL `gpu`, offscreen Vulkan on llvmpipe | 22.394 / 32.556 ms | 21.688 / 31.650 ms |

Both builds reported 0.8 allocated OCaml bytes and one binding draw per frame. The frame-time
differences were within run-to-run variation. Neither test measures the cost of a depth pass.

## Tilemap benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/tilemap_benchmark/tilemap_benchmark.exe
```

The benchmark generates a map with 4,096 × 4,096 tiles by default. Each tile is 16 × 16 pixels and
stores one byte that selects an image from a shared atlas. The map data takes 16 MiB. The camera
moves by a fixed step of seven pixels horizontally and five pixels vertically per frame. It reverses
direction at the map edges.

Each frame, the benchmark finds the tiles that intersect the viewport, including partial tiles at
the edges. It puts them into one reusable batch in row order. It does not scan the whole map or
upload the atlas again. At the default output size of 1280 × 720, the batch holds at most 3,726
visible tiles.

Use `--map-width` and `--map-height` to change the number of tiles. Use `--tile-size` to change both
pixel dimensions of a tile. The benchmark also accepts `--width`, `--height`, `--driver`,
`--warmup`, `--frames`, and `--no-gc-events`, like the atlas benchmark.

### Tilemap results

Both offscreen runs used the default map, tile size, and output size. Each run measured 30 frames
after five warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml 5.5.2.
Both runs used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 5.496 / 6.173 / 6.583 ms | 0.813 / 1.151 / 1.212 ms |
| Scene update and draw recording, p50 / p95 / p99 | 0.306 / 0.324 / 0.333 ms | 0.251 / 0.415 / 0.439 ms |
| `Renderer.present` call, p50 / p95 / p99 | 5.187 / 5.849 / 6.278 ms | 0.563 / 0.804 / 0.816 ms |
| OCaml allocations | 51.2 bytes/frame | 51.2 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 128.1 MiB | 101.2 MiB |
| Binding draw calls | 1/frame | 1/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

The allocation rate stayed the same in a smaller release run with a batch capacity of 70 tiles.
Most of the frame time difference was in `Renderer.present`. The runs do not measure GPU time, and
the Vulkan run used a software driver.

## Isometric benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/isometric_benchmark/isometric_benchmark.exe
```

The default scene has 20,000 moving sprites. Each sprite draws a translucent diamond from a shared
atlas of 24 × 24 pixel images. The atlas has 64 regions and uploads once. The layout projects one
world axis down and to the right, and the other down and to the left.

The sprites move by fixed steps and bounce at the edges of the scene. Each frame, the benchmark
sorts the sprites back to front by their projected vertical position. If two sprites have the same
depth, the lower sprite ID draws first. The sort groups sprites by integer depth in reusable
arrays. The benchmark rebuilds one batch in this order so overlapping sprites blend correctly.

Use `--sprites` to change the sprite count. The benchmark also accepts `--width`, `--height`,
`--driver`, `--warmup`, `--frames`, and `--no-gc-events`. The default output is 1280 × 720.

### Isometric results

Both offscreen runs used the default 20,000 sprites and output size. Each run measured 30 frames
after five warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml 5.5.2.
Both runs used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 33.700 / 36.655 / 38.413 ms | 4.053 / 5.232 / 5.540 ms |
| Scene update and draw recording, p50 / p95 / p99 | 1.953 / 2.219 / 3.036 ms | 1.682 / 2.236 / 2.797 ms |
| `Renderer.present` call, p50 / p95 / p99 | 31.745 / 34.783 / 35.377 ms | 2.335 / 2.893 / 3.065 ms |
| OCaml allocations | 3.2 bytes/frame | 3.2 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 147.9 MiB | 90.5 MiB |
| Binding draw calls | 1/frame | 1/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

Scene update and draw recording includes the sort and batch rebuild. The allocation rate was the
same in a smaller release run with 1,025 sprites. The runs do not measure GPU time, and the Vulkan
run used a software driver.

## GPU instancing benchmark

An instance is one copy of shared geometry. This benchmark uses SDL's GPU API directly. It needs
SDL's Vulkan backend. The compiled shaders come with the benchmark.

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/gpu_instancing_benchmark/gpu_instancing_benchmark.exe
```

The default draws 100,000 sprites at 1280 × 720. Each sprite uses its own 8 × 8 region of the same
generated atlas pattern as the atlas benchmark. The program uploads the atlas, a quad mesh, and the
starting positions and atlas offsets once.

Each frame, the CPU sends the viewport scales and current offset. The vertex shader moves and wraps
the sprites. The benchmark records one indexed draw for all instances. It does not rebuild or upload
the instance buffer during the run.

Use `--sprites` to change the sprite count. Use `--driver vulkan` to select the GPU backend.  The
benchmark also accepts `--width`, `--height`, `--warmup`, `--frames`, and `--no-gc-events`.  It
chooses immediate presentation if available, then mailbox, then VSync. It reports the selected
mode. Keep the window visible during a windowed run so SDL can supply an image.

The draw recording time includes acquisition of the window image. The present call measures
submission, which can include driver waits. Neither time measures GPU execution.

If SDL supports offscreen Vulkan, test sprite sampling and motion without a display:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-gpu-instancing
```

### GPU instancing results

The offscreen run drew 100,000 sprites at 1280 × 720. It measured 30 frames after five warm-up
frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml 5.5.2. The native release
build used mailbox presentation. There is no OpenGL result because the benchmark uses SDL's Vulkan
GPU backend, not the SDL renderer.

| Measurement | SDL GPU (Vulkan, llvmpipe) |
| --- | ---: |
| CPU frame time, p50 / p95 / p99 | 43.899 / 46.034 / 46.619 ms |
| Scene update and draw recording, p50 / p95 / p99 | 0.035 / 0.046 / 0.051 ms |
| `Gpu.submit_command_buffer` call, p50 / p95 / p99 | 43.863 / 45.999 / 46.583 ms |
| OCaml allocations | 787.2 bytes/frame |
| Garbage collection pauses | 0 |
| Peak resident process memory | 188.6 MiB |
| Binding draw calls | 1/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable |

The Vulkan run used a software driver. A smaller release run with 1,025 sprites reported the
same OCaml allocation rate.

## Lighting benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/lighting_benchmark/lighting_benchmark.exe
```

The default scene has 256 colored lights with a diameter of 128 pixels. Each light moves by a fixed
step and bounces at the edges. The lights reuse one sprite batch and one texture.  The texture fades
from the center of the light to the edge.

Each frame starts with ambient light, the color present without any moving lights. The renderer adds
the lights into a light map, a texture the size of the output. It draws a checkerboard background
and multiplies its colors by the light map. This uses three binding draws per frame.  The renderer
can flush draws at the target switch, so that work counts as draw recording time.

Use `--lights` to set the light count and `--diameter` to set the size in pixels. The diameter must
be smaller than both output dimensions. The benchmark also accepts `--width`, `--height`,
`--driver`, `--warmup`, `--frames`, and `--no-gc-events`.

If SDL supports offscreen OpenGL and Vulkan, run the lighting pixel tests on both renderers:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-lighting-renderers
```

### Lighting results

Both offscreen runs used 256 lights at 1280 × 720. Each run measured 300 frames after 60 warm-up
frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml 5.5.2. Both runs used a
native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 10.724 / 12.814 / 14.191 ms | 0.026 / 0.272 / 0.387 ms |
| Scene update and draw recording, p50 / p95 / p99 | 0.038 / 0.052 / 0.075 ms | 0.023 / 0.263 / 0.375 ms |
| `Renderer.present` call, p50 / p95 / p99 | 10.682 / 12.781 / 14.150 ms | 0.003 / 0.008 / 0.017 ms |
| OCaml allocations | 112.3 bytes/frame | 112.3 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 109.8 MiB | 84.5 MiB |
| Binding draw calls | 3/frame | 3/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

These are CPU frame times. The OpenGL run can queue work that finishes after the timed frame.  The
Vulkan run used a software driver. The table does not compare GPU execution times.

## Text benchmark

With SDL_ttf installed, run the native release build from the repository root:

```sh
dune exec --profile release ./benchmarks/text_benchmark/text_benchmark.exe
```

The default draws 2,048 labels at 1280 × 720. It uses the same
[DejaVu Sans font](../examples/music_player/assets/LICENSE.md) as the Music Player, at 10 points.
The benchmark measures the labels at startup to lay them out in a grid without overlap.

Each label is a three-digit counter. The benchmark makes the strings for `000` through `999` before
the run. Each frame, it advances every counter and draws it with one binding call. It reuses the
text objects and one SDL_ttf renderer text engine. The engine stores glyph images in shared
textures. The benchmark does not create a new surface or texture for each label.

Use `--labels` to set the number of labels. Use `--font` to select another font file and
`--font-size` to set its size in points. If the labels do not fit, use fewer labels, a smaller font,
or a larger output. The benchmark also accepts `--width`, `--height`, `--driver`, `--warmup`,
`--frames`, and `--no-gc-events`.

If SDL supports offscreen OpenGL and Vulkan, run the text pixel tests on both renderers:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-text-renderers
```

### Text results

Both offscreen runs updated and drew 2,048 labels per frame. Each run measured 300 frames after 60
warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20, SDL_ttf 3.2.2, and OCaml
5.5.2. SDL_ttf used HarfBuzz. Both runs used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 7.143 / 8.450 / 9.331 ms | 2.704 / 3.550 / 4.323 ms |
| Scene update and draw recording, p50 / p95 / p99 | 2.724 / 3.015 / 3.732 ms | 2.474 / 2.694 / 2.822 ms |
| `Renderer.present` call, p50 / p95 / p99 | 4.416 / 5.346 / 6.436 ms | 0.191 / 1.056 / 1.579 ms |
| OCaml allocations | 0.3 bytes/frame | 0.3 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 122.3 MiB | 90.6 MiB |
| Binding draw calls | 2,048/frame | 2,048/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

The allocation count covers the OCaml heap, not the native work in SDL_ttf. A smaller release run
with 128 labels reported the same OCaml allocation rate. The Vulkan run used a software driver. The
table does not compare GPU execution times.

## Asset streaming benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/asset_streaming_benchmark/asset_streaming_benchmark.exe
```

The default scene moves 16,384 sprites from one 1024 × 1024 texture atlas. The benchmark divides it
into 64 pages of 128 × 128 pixels. Each frame, it replaces four pages with `Texture.update` and
draws one batch. This uploads 256 KiB of pixel data per frame without replacing the texture.

The benchmark prepares the source images before the run. It replaces the pages in order and changes
the source images on each pass through the atlas. The timed work includes uploads and rendering, not
file reads or image decoding.

Use `--uploads-per-frame` to change the upload count from 0 to 64. Set it to zero to run the same
moving scene without uploads. Use `--sprites` to change the number of sprites. The benchmark also
accepts `--width`, `--height`, `--driver`, `--warmup`, `--frames`, and `--no-gc-events`.

If SDL supports offscreen OpenGL and Vulkan, test the page uploads on both renderers:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-asset-streaming-renderers
```

### Asset streaming results

Both offscreen runs drew 16,384 sprites and uploaded 256 KiB per frame at 1280 × 720. Each run
measured 300 frames after 60 warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL
3.4.20 and OCaml 5.5.2. Both runs used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 12.431 / 16.022 / 17.707 ms | 1.029 / 2.183 / 2.795 ms |
| Scene update and draw recording, p50 / p95 / p99 | 0.843 / 1.169 / 1.387 ms | 0.638 / 1.153 / 1.607 ms |
| `Renderer.present` call, p50 / p95 / p99 | 11.546 / 14.823 / 16.462 ms | 0.396 / 0.965 / 1.753 ms |
| OCaml allocations | 64.3 bytes/frame | 64.3 bytes/frame |
| Garbage collection pauses | 0 | 0 |
| Peak resident process memory | 146.7 MiB | 93.1 MiB |
| Binding draw calls | 1/frame | 1/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

Scene update and draw recording includes the upload calls. These are CPU times, not GPU upload or
execution times. The Vulkan run used a software driver.

## Resource churn benchmark

From the repository root, run the native release build:

```sh
dune exec --profile release ./benchmarks/resource_churn_benchmark/resource_churn_benchmark.exe
```

The default creates 64 surfaces and 64 textures per frame. Each surface is 64 × 64 pixels. The
benchmark fills it with a color, makes a texture from it, and releases the surface. It draws the
textures in a grid. Texture creation receives 1 MiB of source pixels per frame.

The textures stay open through `Renderer.present`. The next frame releases them before it creates
new ones. Scene update and draw recording includes these releases, creation, and draws. The last set
of textures closes after the measured frames. If there is no warm-up, the first measured frame has
no previous textures to release.

Use `--pairs` to set the number of surface and texture pairs. Use `--size` to set their width and
height in pixels. The grid must fit in the output. The benchmark also accepts `--width`, `--height`,
`--driver`, `--warmup`, `--frames`, and `--no-gc-events`.

If SDL supports offscreen OpenGL and Vulkan, test drawing and cleanup on both renderers:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-resource-churn-renderers
```

### Resource churn results

Both offscreen runs used 64 surface and texture pairs per frame at 1280 × 720. Each run measured 300
frames after 60 warm-up frames. The host ran Linux on an Intel i7-1165G7 with SDL 3.4.20 and OCaml
5.5.2. Both runs used a native release build, and SDL reported VSync off.

| Measurement | SDL `gpu` (Vulkan, llvmpipe) | SDL `opengl` |
| --- | ---: | ---: |
| CPU frame time, p50 / p95 / p99 | 4.776 / 6.287 / 8.326 ms | 1.152 / 1.443 / 2.169 ms |
| Scene update and draw recording, p50 / p95 / p99 | 1.353 / 1.866 / 2.446 ms | 1.103 / 1.383 / 2.064 ms |
| `Renderer.present` call, p50 / p95 / p99 | 3.370 / 4.488 / 6.108 ms | 0.050 / 0.073 / 0.105 ms |
| OCaml allocations | 22,016.3 bytes/frame | 22,016.3 bytes/frame |
| Garbage collection pauses | 3 (0.119 ms total, 0.058 ms longest) | 3 (0.154 ms total, 0.075 ms longest) |
| Peak resident process memory | 114.8 MiB | 84.5 MiB |
| Binding draw calls | 64/frame | 64/frame |
| GPU frame time, GPU memory, backend draw count | Unavailable | Unavailable |

The allocation count covers the OCaml heap, not native surface or texture storage. The Vulkan run
used a software driver. The table does not compare GPU execution times.

## Measurements

- CPU frame time: Measure the time to update the scene, record draws, and submit a frame. Separate
  waits for the GPU or display if the backend reports them.
- GPU frame time: Use GPU timestamps or a profiler when available. If neither provides GPU time,
  report it as unavailable. Waiting for a fence does not measure GPU frame time.
- Frame-time percentiles: Report the median (p50), p95, and p99 in milliseconds. A p95 of 10 ms
  means that 95% of measured frames took 10 ms or less.
- OCaml allocations: Report bytes allocated per frame.
- Garbage collection pauses: Report how often collection pauses the program and how long the pauses
  last.
- Memory consumption: Report peak process memory and GPU memory when the tools report it.
- Draw call count: Report draws per frame. Count binding calls and backend draws separately when
  both counts are available. One binding call can turn into several draws.

## Compare runs

Keep the workload fixed between runs. If the camera moves, use the same path. Exclude warm-up frames
from the results. Record the workload size, output size, and number of measured frames.  Record the
CPU and GPU models, operating system, and driver version. Record the SDL version, OCaml version, and
build profile. State whether presentation waits for the display to refresh (VSync).
