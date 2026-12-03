# Rift Observatory

![An orange and cyan gate surrounds a spiral of violet clouds and sparks.](preview.webp)

A metal gate frames a nebula. Crystals orbit the gate as sparks move through the opening. A click
sends a wave through the clouds and increases the number of sparks.

## Run the example

The example needs SDL3 with Vulkan support and a working Vulkan driver. The compiled shaders come
with the example. You do not need a shader compiler, SDL add-ons, or external assets to run it.

From the repository root, run:

```sh
dune exec --profile release ./examples/rift_observatory/rift_observatory.exe
```

| Control | Action |
| --- | --- |
| Left drag | Orbit the gate. |
| Left click | Send a pulse. |
| Mouse wheel | Zoom. |
| `B` | Switch between Smooth and Bloom. |
| `Space` | Pause or resume the animation. |
| `Home` | Reset the view. |
| `Esc` | Exit. |

Use `--mode bloom` to start in Bloom. Use `--particles` to set the spark capacity and `--seed` to
change the pattern. Use `--width` and `--height` to set the image size. The image keeps its shape
when you resize the window.

## How it draws

A compute shader runs on the GPU without drawing. Two compute passes build the nebula texture. The
first writes the cloud pattern into a storage image, which a compute shader can read. The second
writes the colors into a texture that the portal can sample.

The pulse changes how many sparks move. A compute shader writes the workgroup count, which tells the
GPU how many groups of threads to run. The next dispatch reads that count from the GPU buffer.  The
vertex shader reads the spark positions directly from shared storage. It skips inactive sparks.

The gate and crystals use depth testing, which lets nearby surfaces hide farther ones. A stencil
mask marks the opening without writing color. The nebula and sparks draw only inside that mask.

Smooth tries four samples per pixel first. If the device does not support multisampling with the
selected stencil format, it uses a single sample. Bloom instead draws to two single-sample color
textures. The second stores the bright regions. The final pass blurs those regions and adds the
result to the scene.

## Test and capture

On Linux with offscreen Vulkan, run the test without opening a window:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan dune build --force @runtest-rift
```

The test draws both modes and reads back their pixels. It checks that the portal is brighter than
the background, that Bloom adds light, and that a pulse increases the GPU workload.

To save an offscreen frame as a PPM image, run:

```sh
SDL_VIDEO_DRIVER=offscreen SDL_GPU_DRIVER=vulkan \
  dune exec --profile release ./examples/rift_observatory/rift_observatory.exe -- \
  --mode bloom --frames 24 --capture /tmp/rift.ppm
```

## Rebuild the shaders

If you edit a shader, use `glslangValidator` and `spirv-val` to rebuild and check the compiled
files. Run this script from the repository root:

```sh
sh examples/rift_observatory/shaders/build.sh
```
