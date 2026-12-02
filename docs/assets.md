# Streams, images, and text

## Find asset and save directories

Use `Sdl3.Path.base` to find assets relative to the application, not the working directory. A macOS
app bundle normally uses its `Resources` directory. Do not assume you can write there.

Use `Sdl3.Path.pref` for saved games and user configuration. SDL creates the directory if needed.
Keep the organization and application names stable so users can find their data after an upgrade.
On Linux, if `XDG_DATA_HOME` is empty, unset it or set it to an absolute directory.

```ocaml
let asset_path file = Filename.concat (Sdl3.Path.base ()) file

let save_path file =
  let directory = Sdl3.Path.pref ~org:"Example Studio" ~app:"Island Builder" in
  Filename.concat directory file
```

Call both functions on the main thread. They need no SDL context. Use OCaml's standard library to
read and write ordinary files.

## Use file and memory streams

A stream reads or writes bytes. Use `Io.seek` to change the byte position in a seekable stream.
Open a binary file with `Io.open_file`. The file mode determines whether you can call `Io.read`,
`Io.write`, or both. Use `Io.with_file` to close the file when a function exits.

A bigarray is a buffer outside the OCaml heap. Use `Io.of_memory` to read an existing bigarray.  Use
`Io.of_memory_rw` to read or change it. Neither call copies the bigarray. The stream keeps the
buffer alive until you call `Io.close`. A memory stream has a fixed size.

Load BMP images, SDL3_image images and textures, or SDL3_mixer audio from a readable stream. Save
BMP, PNG, or JPEG data to a writable stream. These calls leave the stream open and do not retain
it. `Sdl3_ttf.Font.open_io` keeps using the stream. Close the font before you use or close that
stream again. Keep the buffer of a memory stream unchanged until you close the font.

```ocaml
let load_bmp context path =
  Sdl3.Io.with_file context ~mode:Read path Sdl3.Surface.load_bmp_io
```

## Decode BMP assets on a worker domain

An OCaml domain can run code in parallel with the main thread. Use `Image_data.load_bmp` to open and
decode a trusted BMP file on a worker domain. Use `Image_data.load_bmp_memory` for a bigarray that
already holds the encoded file. Keep the input buffer unchanged until the load returns.

The result holds only the image size and a buffer of RGBA bytes. The binding frees the temporary SDL
surface on the thread that loaded it. The pixel buffer can outlive SDL and needs no explicit
cleanup. The binding does not create a domain or manage a queue for you. If you load many files,
reuse a small group of domains to limit the number of images in memory at once.

```ocaml
open Sdl3

let start_load context path =
  Domain.spawn (fun () -> Image_data.load_bmp context path)

let upload_loaded_bmp renderer job =
  let image = Domain.join job in
  Texture.of_image_data renderer image
```

Call `upload_loaded_bmp` on the main thread. `Domain.join` waits for the result and raises any
exception from the load. If you need to keep drawing without waiting, use a synchronized queue or an
atomic value to receive completed images. Keep their bytes unchanged during upload. For the GPU API,
pass `image.rgba` to `Gpu.write_upload_buffer` on the main thread.

Keep the SDL context open until all loading jobs finish. Join them even if the game loop raises an
exception. `Sdl3.quit` refuses to close a context during a load. If it refuses, finish the jobs and
call it again. Destroy each uploaded texture on the main thread before destroying its renderer.

Only the new BMP loaders support this workflow. The existing `Surface`, `Io`, and SDL_image loaders
still require the main thread. In SDL 3.4.22, the PNG decoder shares error state across threads. Do
not use the BMP API for PNG files.

## Compose images in memory

A surface is a pixel buffer in memory. A blit copies pixels between surfaces. Use `Surface.blit
source target` to copy at the original size. Pass `~src` to select a rectangle.  Pass `~dst` to
place the copy. An unscaled blit uses only the destination rectangle's `x` and `y`.

Use `Surface.blit_scaled` to copy into a destination rectangle of a different size. Keep the source
rectangle inside the source. The default, `Nearest`, keeps hard pixel edges. For smooth edges, use
`~scale_mode:Linear` with true-color surfaces, which store colors instead of indices.

A color key marks one pixel value as transparent. Use `Surface.set_color_key` to set it. For a
surface with an alpha channel, set the blend mode to `Blend_mode.None` to blit with the key instead
of alpha. If you scale a keyed sprite with linear filtering or clip a scaled copy, convert the
source to `Rgba32` first. The conversion puts transparency in the alpha channel.

When a nearest scaled blit copies a keyed `Index8` source, it skips the key index. Another index
with the same color still draws. The binding uses a temporary surface for this copy because SDL
3.4.22 can otherwise skip every pixel. To reuse a scaled sprite, call `Surface.scale` once, then use
`Surface.blit` for each copy.

`Surface.scale` and `Surface.convert` make new surfaces. Destroy each result separately.
`Surface.flip` changes the original surface.

A texture is an image that a renderer can draw. A texture atlas holds several images in one
texture. Copy the images into one surface, then upload it with `Texture.of_surface`. The texture
keeps its own copy, so destroy the surface after the upload. See [Draw from a texture
atlas](rendering.md#draw-from-a-texture-atlas) to draw its regions.

## Edit pixels during a lock

Use `Surface.with_lock` to read or change pixels during a function call. Use `Surface.Locked` to
access the pixels. A surface lock keeps the old pixels, unlike a streaming texture lock. The binding
ends the lock even if the function raises an exception. Writes before the exception stay in the
surface. Do not use the locked view after the function exits.

For a generated image, fill a reusable bigarray, then call `Surface.Locked.copy_from`. Use the
surface's byte order. For `Rgba32`, put red, green, blue, and alpha in that order. Pass `~pitch` for
the byte distance between rows. The last row does not need padding. Use `copy_to` to read back rows
without changing their format. Use `Surface.read_rgba` outside the lock to convert to RGBA.

## Swap palettes on indexed sprites

A palette is a table of colors. An `Index8` surface stores one byte per pixel. That byte selects an
entry in the palette. When you change the palette, the same pixel indices select new colors.  For
example, two factions can use the same sprite shape with different uniform colors.

Set the pixel indices with `Surface.Locked.set_index`, or copy a buffer of indices with
`Surface.Locked.copy_from`. Call `Surface.set_color_key sprite (Some (Index 0))` to make index zero
transparent in a blit. The key still selects index zero after a palette swap.

This function takes an `Index8` sprite with a key already set. It copies the sprite to an atlas
using the colors for one faction. The surface keeps a reference to the palette until it changes
palettes or is destroyed.

```ocaml
open Sdl3

let add_faction sdl sprite atlas ~x ~y colors =
  let palette = Surface.Palette.create sdl colors in
  Fun.protect
    ~finally:(fun () -> Surface.Palette.destroy palette)
    (fun () -> Surface.set_palette sprite palette);
  let dst = Rect.make ~x ~y ~w:0 ~h:0 in
  Surface.blit ~dst sprite atlas
```

Call `add_faction` with a different palette and position for each faction. The atlas keeps the
colors from each copy. To change entries on all surfaces that share an open palette, use
`Surface.Palette.set_colors`. Textures that you already uploaded do not change.

## Load animated images

Use [`Sdl3_image.Animation.load`](../src/image/sdl3_image.mli) for a file. For a readable, seekable
stream, use `Animation.load_io`. SDL_image decodes all frames during the call. You can close the
stream after the call. The available formats depend on the SDL_image build.

Read the image size with `Animation.size` and the number of frames with `Animation.frame_count`.
Frame indices start at zero. Use `Animation.frame_delay_ms` to get the display time for a frame in
milliseconds. Your program chooses when to advance to the next frame.

Use `Animation.copy_frame` if you need a surface or `Animation.frame_texture` if you need a
texture. Both results can outlive the animation. For repeated drawing, upload each frame once and
reuse the textures. Call `Animation.destroy` to free the decoded frames. Destroy the copies and
textures separately.

## Draw reusable text

A text engine prepares character images for drawing. Use
[`Sdl3_ttf.Text_engine.create_surface`](../src/ttf/sdl3_ttf.mli) to draw to surfaces. Use
`Text_engine.create_renderer` to draw with one renderer. Call `Text.create` with the engine, a font,
and a UTF-8 string. The engine determines which draw function you can call.

Keep the text object across frames. Change its contents with `Text.set_string`. Use `Text.set_color`
to change its color. Use `Text.set_wrap_width` to set the line width in pixels.  `Text.size`
measures the text.

Use `Text.draw_surface` to draw to a surface. Use `Text.draw_renderer` to draw to the current target
of the renderer. The draw and size calls prepare the text after a change. If you need to prepare the
text earlier, call `Text.update`.

Use `Text.destroy` before closing the font or destroying the engine. If an engine uses a renderer,
destroy the engine first. Close all fonts and engines before quitting SDL_ttf.

If you need one texture for a whole label, use `Font.render` to draw text to a surface. Use
`Surface.read_rgba` to copy the surface into a buffer for upload. To draw glyph geometry directly,
use a [GPU text engine](gpu.md#draw-text-from-a-glyph-atlas).

## Style and lay out text

A glyph is a shape that a font draws. Use `Font.set_style` to add bold, italic, underline, or
strikethrough. Pass `[]` to keep only the styles built into the font. Use `Font.set_outline` to set
the outline thickness in pixels. Zero removes the outline.

Hinting adjusts glyph shapes to fit the pixel grid. Use `Font.set_hinting` to choose the amount of
adjustment. Kerning adjusts the space between a pair of glyphs. Use `Font.set_kerning` to turn this
adjustment on or off. `Font.glyph_metrics` reads the bounds and advance for one code point.  The
advance is the distance to the next glyph before kerning.

Use `Font.set_wrap_alignment` to align lines to the left, center, or right. A font setting affects
all text objects that use the font. Use separate font handles if two labels need different settings.

```ocaml
open Sdl3_ttf

let style_title font text =
  Font.set_style font [ Bold; Underline ];
  Font.set_wrap_alignment font Center;
  Text.set_wrap_width text 320
```

If a glyph is missing, SDL_ttf tries the fonts added with `Font.add_fallback` in order. Match the
primary font's size, style, and outline. A fallback cannot have its own fallback list. Remove a font
from all fallback lists before you close it. Closing a primary font releases its links but leaves
the fallbacks open.

Shaping chooses and places glyphs for a string. Use `Font.set_direction` and `Font.set_script` to
set defaults. For one text object, use `Text.set_direction` and `Text.set_script` to override those
defaults. Pass a four-letter script code such as `"Arab"`. Pass `None` on a text object to restore
the font setting. Use `has_harfbuzz ()` to find out if the SDL_ttf build supports script selection
and directions other than left to right. These settings apply to the whole text object. SDL_ttf does
not use them to split a paragraph into sections with different directions.

## Edit text and find its bounds

Use `Text.insert` and `Text.delete` to edit a text object without replacing it. Offsets and lengths
count UTF-8 bytes, not characters or glyphs. Each edit must start and end at the edge of a Unicode
code point. For example, `"Aé"` has byte boundaries at 0, 1, and 3. Use `Text.string` to copy the
current contents.

Use `Text.substring_at` to find the layout group for a byte offset. A group can hold several code
points that share one glyph. Use `Text.substring_bounds` to highlight a selection. It returns one
rectangle per covered line and includes whole groups. Use `Text.hit_test` to find the group closest
to a point. Its result includes a byte offset and a rectangle.

These rectangles and query points use the text's top-left corner as the origin. To test a click on
renderer text, [convert the click to drawing coordinates](input.md#convert-input-to-drawing-coordinates)
first. Then subtract the position where you drew the text. See [Text input and the clipboard](input.md#text-input-and-the-clipboard)
for native input and pasting.
