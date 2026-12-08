(** A thin binding for SDL 3.4.22 or later. Load this module on the main thread.
    Except where noted, call the binding on that thread, including all cleanup
    calls. *)

exception Error of string
(** An SDL call failed or a loaded SDL library is too old. For a failed call,
    the message names the SDL function and includes its error if available. *)

type version = { major : int; minor : int; patch : int }

type byte_buffer =
  (int, Bigarray.int8_unsigned_elt, Bigarray.c_layout) Bigarray.Array1.t
(** A one-dimensional bigarray of unsigned bytes. *)

module Byte_buffer : sig
  val blit_string :
    string -> src_pos:int -> byte_buffer -> dst_pos:int -> length:int -> unit
  (** Copy [length] bytes from the string into the buffer. Offsets count bytes
      from zero. Raise [Invalid_argument] before writing if either range is
      outside its storage. A zero-length copy can start at either end. Take
      linear time without an intermediate buffer. No SDL context is needed. Safe
      on any thread. The caller must own the destination range during the copy.
  *)
end

val version : unit -> version
(** The version of the loaded SDL library. Safe on any thread. *)

val is_main_thread : unit -> bool
(** Whether this is the thread that loaded the binding. Safe on any thread. *)

type context

type subsystem =
  | Audio
  | Video
  | Joystick
  | Haptic
  | Gamepad
  | Events
  | Sensor
  | Camera

val init : subsystem list -> context
(** Start SDL with the requested subsystems. Only one context can be open at a
    time. Pass [[]] if you do not need any SDL subsystem. *)

val quit : context -> unit
(** Close SDL. Raise [Invalid_argument] if a resource is open or an image load
    is in progress. Calling this again on a closed context does nothing. *)

val with_init : subsystem list -> (context -> 'a) -> 'a
(** Start SDL and call [quit] when the function exits. Close all resources and
    join image loading jobs inside the function, even if an exception occurs. *)

module Path : sig
  (** Platform directories for application assets and user data. Call on the
      main thread. No SDL context is needed. *)

  val base : unit -> string
  (** Copy SDL's base directory for application assets. It can differ from the
      current working directory. The UTF-8 path ends with a separator. Raise
      [Error] if SDL cannot find a base directory. *)

  val pref : org:string -> app:string -> string
  (** Find the user directory for saves and configuration. SDL creates it if
      needed. The UTF-8 path ends with a separator. Use stable names with
      letters, numbers, and spaces for portability. An empty [org] omits the
      organization directory. [app] must not be empty. Both names must be valid
      UTF-8. Do not use NUL, slashes, backslashes, colons, or the names ["."]
      and [".."]. Raise [Error] if SDL cannot provide the directory. *)
end

module Io : sig
  (** File and memory streams. The caller owns each stream and closes it with
      [close]. Use any live SDL context. No subsystem is needed. *)

  type 'access t
  (** The type parameter specifies whether a stream supports reading, writing,
      or both. *)

  type _ file_mode =
    | Read : [ `Read ] file_mode  (** Open an existing file for reading. *)
    | Write : [ `Write ] file_mode  (** Create or empty a file for writing. *)
    | Append : [ `Write ] file_mode
        (** Create a file if needed. Write at the end, even after a seek. *)
    | Update : [ `Read | `Write ] file_mode
        (** Read and write an existing file. Keep its contents. *)
    | Create : [ `Read | `Write ] file_mode
        (** Create or empty a file for reading and writing. *)
    | Append_update : [ `Read | `Write ] file_mode
        (** Read and append to a file. Create it if needed. *)

  type origin = Start | Current | End

  val open_file : context -> mode:'access file_mode -> string -> 'access t
  (** Open a file in binary mode. Seek when you switch between reading and
      writing on the same file stream. *)

  val with_file :
    context -> mode:'access file_mode -> string -> ('access t -> 'a) -> 'a
  (** Close the stream when the function exits, even if it raises. Close any
      resource that uses the stream before the function exits. *)

  val of_memory : context -> byte_buffer -> [ `Read ] t
  (** Open a read-only stream over a nonempty buffer. The stream keeps the
      buffer alive without copying it. Use [Bigarray.Array1.sub] to select a
      region of a larger buffer. *)

  val of_memory_rw : context -> byte_buffer -> [ `Read | `Write ] t
  (** Read or write a nonempty buffer without copying it. The stream size is the
      buffer size and does not grow. Writes change the original buffer. *)

  val close : 'access t -> unit
  (** Close the stream, including its file if it has one. Close any resource
      that uses the stream first. If closing raises [Error], the stream is still
      closed. Calling [close] again does nothing. *)

  val size : 'access t -> int64
  val tell : 'access t -> int64

  val seek : 'access t -> from:origin -> int64 -> int64
  (** Move by the given byte offset relative to [from]. Return the new byte
      position. Memory streams limit the position to the buffer bounds. *)

  val read : [> `Read ] t -> byte_buffer -> offset:int -> length:int -> int
  (** Read up to [length] bytes into the buffer at [offset]. Return the byte
      count. Return zero at end of input or if [length] is zero. The buffer
      range must not overlap the stream's backing memory. *)

  val write : [> `Write ] t -> byte_buffer -> offset:int -> length:int -> unit
  (** Write the buffer range at [offset]. A short write raises [Error] after
      writing as many bytes as SDL can. The range must not overlap the stream's
      backing memory. *)

  val flush : [> `Write ] t -> unit
  (** Flush pending output. *)
end

module Color : sig
  type t = private { r : int; g : int; b : int; a : int }

  val rgba : int -> int -> int -> int -> t
  (** Make a color. Each component must be in [0, 255]. *)

  val rgb : int -> int -> int -> t
  (** Make an opaque color. *)
end

module Rect : sig
  type t = { x : int; y : int; w : int; h : int }

  val make : x:int -> y:int -> w:int -> h:int -> t
end

module Frect : sig
  type t = { x : float; y : float; w : float; h : float }

  val make : x:float -> y:float -> w:float -> h:float -> t
end

module Pixel_format : sig
  type t =
    | Rgba32
    | Bgra32
    | Rgb24
    | Index8  (** [Index8] stores a one-byte palette index per pixel. *)
end

module Display : sig
  (** Queries for connected displays. Start SDL with [Video]. *)

  type id

  type mode = { w : int; h : int; pixel_density : float; refresh_rate : float }
  (** [w] and [h] are in display coordinates. Multiply by [pixel_density] for
      pixels. [refresh_rate] is in hertz, or zero if SDL does not know it. *)

  val id_to_int32 : id -> int32
  val list : context -> id list
  val primary : context -> id
  val name : context -> id -> string
  val bounds : context -> id -> Rect.t

  val usable_bounds : context -> id -> Rect.t
  (** Display bounds minus areas that the system reserves. *)

  val content_scale : context -> id -> float
  (** The display's suggested scale for text and other content. *)

  val desktop_mode : context -> id -> mode
  (** The mode that the desktop uses outside fullscreen. *)

  val current_mode : context -> id -> mode
  (** The mode in use now. A fullscreen window can change it. *)

  val fullscreen_modes : context -> id -> mode list
  (** Copy the fullscreen modes in the order SDL reports them. *)
end

module Blend_mode : sig
  type factor =
    | Zero
    | One
    | Src_color
    | One_minus_src_color
    | Src_alpha
    | One_minus_src_alpha
    | Dst_color
    | One_minus_dst_color
    | Dst_alpha
    | One_minus_dst_alpha

  type operation = Sum | Subtract | Reverse_subtract | Minimum | Maximum
  type equation = { src : factor; dst : factor; op : operation }

  type custom
  (** A mode made by [compose]. *)

  type t = None | Blend | Add | Mod | Mul | Custom of custom

  val compose : color:equation -> alpha:equation -> t
  (** Make a blend mode for [Renderer.set_draw_blend_mode] or
      [Texture.set_blend_mode]. The source is the pixel being drawn. The
      destination is the pixel already in the target. Multiply each by its
      factor, then apply [op] to the products. [Subtract] takes source minus
      destination. [Reverse_subtract] takes destination minus source.

      This function needs no SDL context and works on any thread. SDL checks
      support when you set the mode. If the renderer does not support it, the
      setter raises [Error]. The software renderer does not support custom
      equations beyond those that map to SDL's standard modes. *)
end

module Surface : sig
  (** A pixel buffer in memory. Use any live SDL context. No subsystem is
      needed. *)

  type t
  type scale_mode = Nearest | Linear
  type flip = No_flip | Horizontal | Vertical | Both
  type color_key = Color of Color.t | Index of int

  module Palette : sig
    (** An owned color table for [Index8] surfaces. *)

    type t

    val create : context -> Color.t array -> t
    (** Create 256 entries. Copy up to 256 colors starting at index zero and
        leave the remaining entries opaque white. *)

    val set_colors : t -> first:int -> Color.t array -> unit
    (** Replace consecutive entries starting at [first]. Indices start at zero.
        The whole range must fit. All surfaces that use this table see the new
        colors. Textures already made from them stay unchanged. *)

    val destroy : t -> unit
    (** Release the caller's reference. Surfaces that use this palette keep
        their own references. Calling [destroy] again does nothing. *)
  end

  val create : ?format:Pixel_format.t -> context -> w:int -> h:int -> t
  (** Create a surface with zeroed pixels. The default format is [Rgba32]. An
      [Index8] surface starts with an opaque white palette. Dimensions must be
      positive. The byte size, including row padding, must fit a C [int]. *)

  val load_bmp : context -> string -> t
  val save_bmp : t -> string -> unit

  val load_bmp_io : [> `Read ] Io.t -> t
  (** Read a BMP from the current position in a seekable stream. The stream
      stays open and the surface does not retain it. *)

  val save_bmp_io : t -> [> `Write ] Io.t -> unit
  (** Write a BMP to a seekable stream. The stream stays open. Raise
      [Invalid_argument] for an append stream because SDL seeks back to update
      the BMP header. *)

  val destroy : t -> unit
  val size : t -> int * int

  val format : t -> Pixel_format.t option
  (** Return [None] if the format is not listed in [Pixel_format]. *)

  val fill : ?rect:Rect.t -> t -> Color.t -> unit
  val read_pixel : t -> x:int -> y:int -> Color.t

  val read_rgba : t -> byte_buffer -> unit
  (** Copy the whole surface into the buffer in red, green, blue, alpha byte
      order. Rows have no padding. SDL converts other pixel formats to RGBA.
      Raise [Invalid_argument] if the buffer holds fewer than
      [4 * width * height] bytes. Bytes after the image stay unchanged. *)

  val blit : ?src:Rect.t -> ?dst:Rect.t -> t -> t -> unit
  (** [blit source target] copies pixels from [source] to [target] without
      scaling. The surfaces must be distinct. If [src] is absent, use the whole
      source. Use only [x] and [y] of [dst], or [(0, 0)] if it is absent. SDL
      clips the copy to both surfaces. The source controls blending. Use formats
      with whole bytes per pixel. The surface dimensions must be at most 65,535
      pixels. *)

  val blit_scaled :
    ?src:Rect.t -> ?dst:Rect.t -> ?scale_mode:scale_mode -> t -> t -> unit
  (** Like [blit], but resize the source region to fit the destination
      rectangle. Both rectangles default to the respective whole surface. The
      source rectangle must lie inside the source. SDL clips to the destination.
      Empty rectangles draw nothing. The default scale mode is [Nearest].

      When scaling, the width and height of each rectangle must be at most
      32,767 pixels. For linear filtering, use true-color surfaces and no source
      color key. If a scaled copy is clipped at the destination and the source
      has a color key, convert the source to [Rgba32] first. *)

  val convert : t -> format:Pixel_format.t -> t
  (** Copy into a new surface with the requested format. You can destroy the
      source first. If the destination format is [Index8], SDL chooses its
      palette and maps colors to that palette. *)

  val scale : ?scale_mode:scale_mode -> t -> w:int -> h:int -> t
  (** Copy at the given size without blending into another image. Destroy the
      result separately. The default scale mode is [Nearest]. Each dimension of
      the source and result must be in [1, 32767]. Use a format with whole bytes
      per pixel. An [Index8] copy always uses nearest sampling. It keeps the
      indices and shares the original palette. The copy keeps any color key. *)

  val flip : t -> flip -> unit
  (** Change the surface in place. [Both] reverses rows and columns. *)

  val set_color_key : t -> color_key option -> unit
  (** Set the source pixel that SDL treats as transparent in copies. [Color c]
      maps the RGB channels to a source pixel and ignores [c.a]. [Index i]
      selects an exact palette entry. Pass [None] to disable the key. For a
      surface with an alpha channel, use blend mode [Blend_mode.None] if you
      want blits to use the key instead of source alpha. *)

  val set_blend_mode : t -> Blend_mode.t -> unit
  (** Select how SDL combines this source with the destination in a blit. Custom
      equations that do not map to a standard mode raise [Error]. *)

  val set_palette : t -> Palette.t -> unit
  (** Change the colors of an [Index8] surface without changing its pixel
      indices. The surface retains its own reference to the palette. *)

  module Locked : sig
    (** Access to the pixels of one surface. All operations raise
        [Invalid_argument] after the lock ends. *)

    type t

    val size : t -> int * int
    val read_pixel : t -> x:int -> y:int -> Color.t

    val set_pixel : t -> x:int -> y:int -> Color.t -> unit
    (** Write one color in the surface's format. An indexed surface maps it to a
        palette entry. Coordinates must be inside the surface. *)

    val read_index : t -> x:int -> y:int -> int

    val set_index : t -> x:int -> y:int -> int -> unit
    (** Read or write an exact pixel index on an [Index8] surface. A written
        index must exist in the current palette. *)

    val copy_from : t -> byte_buffer -> pitch:int -> unit
    (** Copy rows from the buffer into the whole surface. Use the surface's byte
        order: RGBA, BGRA, RGB, or one palette index per pixel. Only the four
        formats in [Pixel_format] support this operation.

        [pitch] is the byte distance between buffer rows. It must cover at least
        one row of pixels. The last row does not need padding. SDL does not
        retain the buffer. Do not change it during the call. *)

    val copy_to : t -> byte_buffer -> pitch:int -> unit
    (** Copy rows in the same format as [copy_from]. Leave all buffer bytes
        outside the pixels, including padding, unchanged. *)
  end

  val with_lock : t -> (Locked.t -> 'a) -> 'a
  (** Run the callback on the main thread with read and write access. The lock
      preserves existing pixels. It ends when the callback returns or raises,
      and writes before an exception stay in the surface.

      Use a surface with whole bytes per pixel, not a packed bitmap or a YUV
      surface. Destroy any software renderer for the surface before locking it.
      During the callback, do not lock, destroy, or use the surface for a copy,
      save, or draw. Use [Locked] to access the pixels. You can still call
      [size] and [format]. *)
end

module Image_data : sig
  (** Decode trusted BMP assets on any thread, including an OCaml worker domain.
      Use a live SDL context. No subsystem is needed. These calls run to
      completion on the calling thread. They do not create threads or keep SDL
      surfaces open. Join loading jobs before calling [quit]. The decoded byte
      count must fit both an OCaml [int] and a C [int]. *)

  type t = private { w : int; h : int; rgba : byte_buffer }
  (** The buffer holds [4 * w * h] bytes in red, green, blue, alpha order. Rows
      start at the top and have no padding. The result can outlive the SDL
      context and needs no explicit cleanup. Use a synchronized handoff such as
      [Domain.join] to pass it to another domain. Do not change its bytes while
      another thread reads or uploads them. *)

  val load_bmp : context -> string -> t
  (** Open a BMP file, decode it, and close the file. *)

  val load_bmp_memory : context -> byte_buffer -> t
  (** Decode a nonempty buffer. Keep the input bytes unchanged during this call.
      The result does not retain the input. *)
end

module Window : sig
  type t
  type id

  type flag =
    | Fullscreen
    | Hidden
    | Resizable
    | Borderless
    | High_pixel_density

  type visibility = { hidden : bool; minimized : bool; occluded : bool }

  val create :
    ?flags:flag list -> context -> title:string -> w:int -> h:int -> t

  val destroy : t -> unit
  val id : t -> id
  val id_to_int32 : id -> int32
  val title : t -> string
  val size : t -> int * int
  val size_in_pixels : t -> int * int
  val position : t -> int * int

  val visibility : t -> visibility
  (** Read SDL's current flags for a live window on the main thread. This call
      does not pump events or wait. The flags are independent. Three false
      values do not prove visibility because some backends do not report
      occlusion. *)

  val display : t -> Display.id

  val display_scale : t -> float
  (** The suggested scale for content in this window, relative to its pixel
      size. This can differ from the display's content scale. *)

  val set_title : t -> string -> unit

  val set_icon : t -> Surface.t -> unit
  (** Copy an unlocked surface for the window icon. You can destroy the source
      after the call. Some windowing systems do not support icons. *)

  val set_size : t -> w:int -> h:int -> unit

  val set_minimum_size : t -> w:int -> h:int -> unit
  (** Set the minimum client area size in window coordinates. Each dimension
      must be nonnegative. Zero removes the limit for that dimension. *)

  val set_position : t -> x:int -> y:int -> unit
  (** Request a move to the given screen coordinates. The window manager can
      apply the move later, change the coordinates, or refuse the request. *)

  val set_resizable : t -> bool -> unit
  (** Allow or prevent the user from resizing the window. Raise [Error] if the
      video driver does not support this change. *)

  val set_fullscreen_mode : t -> Display.mode option -> unit
  (** Select a mode for exclusive fullscreen. Use a mode from
      [Display.fullscreen_modes] on the window's current display. All four
      fields must match. If several modes match, use the first in SDL's list.
      Raise [Invalid_argument] if no mode matches. Use [None] for borderless
      fullscreen at the desktop mode.

      This call does not enter fullscreen. Use [set_fullscreen] to do that. If
      the window is already fullscreen, the mode change can take effect later.
  *)

  val set_fullscreen : t -> bool -> unit

  val set_mouse_grab : t -> bool -> unit
  (** Confine the pointer to this window while the window has input focus. Set
      this to [false] to release the grab. Unlike [Mouse.capture], a grab keeps
      the pointer inside the window. *)

  val mouse_grab : t -> bool
  (** Whether SDL reports an active mouse grab for this window. *)

  val show : t -> unit
  val hide : t -> unit
  val minimize : t -> unit

  val maximize : t -> unit
  (** Request to maximize a resizable window. *)

  val restore : t -> unit
end

module Gpu : sig
  (** SDL GPU drawing and window presentation. *)

  type device

  type swapchain
  (** A GPU claim on a window. It manages the images used to present frames. *)

  type command_buffer
  (** A list of GPU operations to submit together. *)

  type render_pass
  (** A group of rendering operations that share the same target image. *)

  type copy_pass
  (** A group of GPU copy operations in a command buffer. *)

  type fence
  (** A handle that signals completion of submitted GPU work. *)

  type vertex
  type fragment

  type 'stage shader
  (** A vertex or fragment program for the GPU. *)

  type _ shader_stage =
    | Vertex : vertex shader_stage
    | Fragment : fragment shader_stage

  type graphics_pipeline
  (** The shaders and drawing state for a render pass. *)

  type index

  type 'kind buffer
  (** GPU memory for vertex data or indices. *)

  type upload_buffer
  (** Temporary memory that holds bytes to copy to the GPU. *)

  type download_buffer
  (** Temporary memory that receives bytes from the GPU. *)

  type texture
  (** A 2D GPU image. An owned texture's use depends on how you allocate it. A
      borrowed texture is read-only and is valid only during its borrow. *)

  type texture_format =
    | R8_unorm  (** One red byte. *)
    | Rgba8_unorm  (** Four bytes in red, green, blue, alpha order. *)
    | Bgra8_unorm  (** Four bytes in blue, green, red, alpha order. *)
    | Rgba8_srgb  (** Like [Rgba8_unorm], with sRGB encoding for RGB. *)
    | Bgra8_srgb  (** Like [Bgra8_unorm], with sRGB encoding for RGB. *)
    | Rgba16_float  (** Four native-endian 16-bit floats in RGBA order. *)
    | Rgb10a2_unorm
        (** A native-endian 32-bit word. Red occupies the low 10 bits, then
            green and blue each occupy 10 bits. Alpha occupies the high 2 bits.
        *)

  type texture_usage =
    | Sampled  (** Read the pixels in a shader. *)
    | Color_target  (** Draw into the texture. *)
    | Sampled_color_target
        (** Draw into and sample the texture in separate passes. *)

  type texture_region = { texture : texture; mip_level : int; rect : Rect.t }
  (** A rectangle in a mip level. Level zero is the full-size image. *)

  type load_op =
    | Load  (** Keep the previous pixels. Load only initialized pixels. *)
    | Clear of Color.t
        (** Set the whole target level to one color. Each color byte maps to a
            component from 0 to 1 before the target format encodes it. *)
    | Dont_care  (** The previous pixels are undefined. *)

  type store_op =
    | Store  (** Keep the pixels after the pass. *)
    | Discard  (** The pixels are undefined after the pass. *)

  type sampler
  (** Rules for how a shader reads pixels from a texture. *)

  type sampler_filter = Nearest | Linear

  type sampler_address =
    | Clamp_to_edge
    | Repeat
    | Mirrored_repeat
        (** Select what to read outside one texture axis. Clamp uses the nearest
            edge. Repeat wraps to the other edge. Mirrored repeat reverses every
            other repeat. *)

  type index_format =
    | Uint16
    | Uint32  (** The width of each unsigned integer in an index buffer. *)

  type vertex_format =
    | Float32
    | Float32x2
    | Float32x3
    | Float32x4
    | Unorm8x4
        (** An attribute's data format. [Unorm8x4] maps four unsigned bytes to
            four values in the range 0 to 1. *)

  type vertex_attribute = {
    location : int;
    format : vertex_format;
    offset : int;
  }
  (** A value read by the vertex shader. Use a unique shader input [location]
      from 0 to 15 across all buffers in the pipeline. The byte [offset] from
      the start of an element must be a multiple of four. *)

  type vertex_layout = { stride : int; attributes : vertex_attribute list }
  (** The layout of one vertex buffer. The [stride] is the byte distance between
      vertices. It must be a positive multiple of four, up to 2048. Supply at
      least one attribute. Each attribute must fit in the stride. *)

  type vertex_input_rate =
    | Per_vertex
    | Per_instance
        (** Advance one element for each vertex or each instance. An instance is
            one copy of the geometry in an instanced draw. *)

  type vertex_buffer_layout = {
    layout : vertex_layout;
    input_rate : vertex_input_rate;
  }
  (** Describe one buffer slot, including how draws advance through it. *)

  module Blend : sig
    type t = { color : Blend_mode.equation; alpha : Blend_mode.equation }
    (** Combine the fragment shader output (source) with the current target
        pixel (destination). Apply [color] to RGB and [alpha] to the alpha
        channel. In the alpha equation, a color factor uses the corresponding
        alpha. [Minimum] and [Maximum] compare the unscaled values, so the GPU
        ignores their factors. *)

    val straight_alpha : t
    (** Multiply source RGB by source alpha before blending. The RGB result adds
        that product to [destination RGB * (1 - source alpha)]. The alpha result
        is [source alpha + destination alpha * (1 - source alpha)]. *)

    val premultiplied_alpha : t
    (** Like [straight_alpha], but the shader must output RGB already multiplied
        by source alpha. *)

    val additive : t
    (** Add [source RGB * source alpha] to destination RGB. Preserve destination
        alpha. *)

    val modulate : t
    (** Multiply source and destination RGB. Preserve destination alpha. *)

    val multiply : t
    (** Add [source RGB * destination RGB] to
        [destination RGB * (1 - source alpha)], as in [Blend_mode.Mul]. Preserve
        destination alpha. *)
  end

  type color_component = Red | Green | Blue | Alpha
  type shader_format = Spirv | Dxbc | Dxil | Msl | Metallib

  type primitive =
    | Triangle_list  (** Separate triangles. *)
    | Triangle_strip  (** Connected triangles. *)
    | Line_list  (** Separate lines. *)
    | Line_strip  (** Connected lines. *)
    | Point_list
        (** Points. Follow the backend's rules for writing a point size in the
            vertex shader. *)

  type present_mode = Vsync | Immediate | Mailbox
  type composition = Sdr | Sdr_linear | Hdr_extended_linear | Hdr10

  val drivers : unit -> string list
  (** The driver names compiled into SDL. This does not check runtime support.
      Safe on any thread. *)

  val supports_shader_formats :
    ?driver:string -> context -> shader_format list -> bool
  (** Test whether SDL can select a driver that accepts at least one format in
      the list. Start SDL with [Video] and pass a nonempty list. *)

  val create_device :
    ?driver:string -> ?debug:bool -> context -> shader_format list -> device
  (** Open a GPU device. Start SDL with [Video] and list the shader formats your
      program can provide. Pass at least one format. If you omit [driver], SDL
      selects the driver. Set [debug] to [true] to enable SDL GPU validation. *)

  val destroy_device : device -> unit
  (** Close a device that you created. Close its renderers and release all its
      resources first. Submit or cancel any open command buffers. For a device
      that a renderer owns, this call raises [Invalid_argument]. Destroy its
      owning renderer instead. *)

  val driver : device -> string
  val shader_formats : device -> shader_format list

  val wait_idle : device -> unit
  (** Wait for the device to finish its submitted work. This makes successful
      downloads in those submissions ready to read. It does not submit any work
      that is still recorded. *)

  val claim_window : device -> Window.t -> swapchain
  (** Claim a window that has no renderer or GPU claim. SDL starts with [Sdr]
      and [Vsync]. The claim keeps the device and window open. *)

  val release_window : swapchain -> unit
  (** Release the claim before destroying the window or device. If a command
      buffer holds an image from this claim, submit that buffer first. Calling
      this again on a released claim does nothing. *)

  val supports_present_mode : swapchain -> present_mode -> bool
  val supports_composition : swapchain -> composition -> bool

  val swapchain_format : swapchain -> texture_format
  (** Return the claim's current image format. Read again after a change in
      swapchain composition. *)

  val set_swapchain_parameters :
    swapchain -> composition:composition -> present_mode:present_mode -> unit
  (** Set the display color format and presentation timing. If a command buffer
      holds an image from this claim, submit that buffer first. SDL can reject
      settings that the window does not support. *)

  val create_shader :
    device ->
    stage:'stage shader_stage ->
    format:shader_format ->
    ?entrypoint:string ->
    ?samplers:int ->
    ?uniform_buffers:int ->
    string ->
    'stage shader
  (** Create a shader from code in [format]. Pass valid code for [stage] and a
      format the device supports. The entry point defaults to ["main"].

      Declare the number of texture and sampler pairs in [samplers] (0 to 16).
      Declare the number of uniform blocks in [uniform_buffers] (0 to 4). Both
      counts default to zero. Use consecutive slots from zero within each group.
      For SPIR-V, use sets 0 and 1 for vertex samplers and uniforms. Use sets 2
      and 3 for fragment samplers and uniforms. For the other formats, follow
      the layout in SDL's [SDL_CreateGPUShader] documentation. The binding does
      not inspect the code. Use {!Storage.create_shader} for storage buffers. *)

  val release_shader : 'stage shader -> unit
  (** Release the shader. Destroy any custom render states that use it first.
      Existing pipelines can still use it. Calling this again on a released
      shader does nothing. *)

  val create_graphics_pipeline :
    ?vertex_layout:vertex_layout ->
    ?vertex_layouts:vertex_buffer_layout list ->
    ?blend:Blend.t ->
    ?color_write_mask:color_component list ->
    device ->
    format:texture_format ->
    vertex:vertex shader ->
    fragment:fragment shader ->
    primitive:primitive ->
    graphics_pipeline
  (** Create a pipeline for a single color target of [format]. Both shaders must
      belong to [device]. No window claim is needed. The pipeline uses no depth
      test or face culling.

      If the vertex shader reads attributes, pass [vertex_layouts] in slot
      order, starting at zero. Use up to 16 slots and 16 attributes in total.
      For one per-vertex slot, you can use [vertex_layout] instead. Do not pass
      both. If neither is set, the pipeline has no vertex buffers.

      Without [blend], fragments replace the target values. If
      [color_write_mask] is present, draws write only the listed channels,
      whether or not blending is enabled. An empty list writes no channels.
      Omitting the mask writes all channels. The mask does not affect clears. *)

  val create_swapchain_pipeline :
    ?vertex_layout:vertex_layout ->
    ?vertex_layouts:vertex_buffer_layout list ->
    ?blend:Blend.t ->
    ?color_write_mask:color_component list ->
    swapchain ->
    vertex:vertex shader ->
    fragment:fragment shader ->
    primitive:primitive ->
    graphics_pipeline
  (** Like [create_graphics_pipeline], using the claim's device and current
      format. The pipeline can also draw into textures with that format. It does
      not keep the claim open. If the swapchain format changes, use a matching
      pipeline. *)

  val release_graphics_pipeline : graphics_pipeline -> unit
  (** Release the pipeline. SDL keeps any work already recorded in command
      buffers valid. If a pass still uses this pipeline, bind another pipeline
      before drawing again. Calling this again on a released pipeline does
      nothing. *)

  val create_vertex_buffer : device -> size:int -> vertex buffer
  (** Allocate space for vertex data. Pass a positive byte size that is a
      multiple of four and fits in an unsigned 32-bit integer. Upload data
      before drawing. *)

  val create_index_buffer :
    device -> format:index_format -> size:int -> index buffer
  (** Allocate space for vertex indices. The same byte size rules apply as for
      [create_vertex_buffer]. Pad an odd number of 16-bit indices with two
      bytes. Pass only the actual index count to the draw call. *)

  val release_buffer : 'kind buffer -> unit
  (** Release a vertex or index buffer. SDL keeps already recorded commands
      valid. Calling this again on a released buffer does nothing. *)

  val create_upload_buffer : device -> size:int -> upload_buffer
  (** Allocate memory for uploads. The same byte size rules apply as for
      [create_vertex_buffer]. *)

  val write_upload_buffer :
    upload_buffer -> ('a, 'b, Bigarray.c_layout) Bigarray.Array1.t -> unit
  (** Copy the native bytes of a nonempty bigarray to the start of the upload
      buffer. Its byte size must fit in the buffer. Only the written bytes are
      valid for new copies. SDL can use separate storage if a recorded copy
      still uses the previous bytes. The bigarray can be reused after this call.
  *)

  val release_upload_buffer : upload_buffer -> unit
  (** Release the upload buffer. SDL keeps already recorded copies valid.
      Calling this again on a released buffer does nothing. *)

  val create_download_buffer : device -> size:int -> download_buffer
  (** Allocate space for downloads. Pass a positive byte size that is a multiple
      of four and fits in an unsigned 32-bit integer. Record at most one pending
      download at a time into this buffer. *)

  val read_download_buffer :
    ?dst_offset:int -> ?pitch:int -> download_buffer -> byte_buffer -> unit
  (** Copy the result of the last download into the bigarray. First call
      [wait_fence] on the fence for that submission or [wait_idle] on the device
      after submission. [fence_signaled] alone is not enough. Raise
      [Invalid_argument] if the download is not ready or if it was canceled. If
      submission or a wait fails, discard the result.

      The bigarray's byte offset defaults to zero. Its pitch is the byte
      distance between rows and defaults to the number of bytes in a row. For a
      buffer download, there is one row. Only the downloaded bytes are copied.
      Padding and other bytes in the bigarray stay unchanged. The last row does
      not need padding in the bigarray.

      This call does not wait for the GPU. Keep the bigarray free of concurrent
      access during the copy. It does not share memory with the download buffer
      and stays valid after you release that buffer. *)

  val release_download_buffer : download_buffer -> unit
  (** Release the buffer and discard its result. SDL keeps already recorded
      copies valid. Release this buffer before closing the device. Calling this
      again on a released buffer does nothing. *)

  val supports_texture_format :
    device -> format:texture_format -> usage:texture_usage -> bool
  (** Ask SDL if the device supports this combination of format and use for a 2D
      texture. This does not check a particular size or allocate an image. *)

  val create_texture :
    ?mip_levels:int ->
    device ->
    format:texture_format ->
    usage:texture_usage ->
    w:int ->
    h:int ->
    texture
  (** Allocate a 2D texture. Width and height must be in [1, 16384]. The mip
      level count defaults to one. It must fit the dimensions, including level
      zero. Each successive level halves each dimension, rounds down, and stops
      at one pixel per axis. Initialize each level before reading it. For
      smaller levels based on level zero, use [generate_mipmaps]. Raise [Error]
      if the device does not support the format and use. *)

  val create_sampled_texture : device -> w:int -> h:int -> texture
  (** Allocate a one-level [Rgba8_unorm] texture with [Sampled] usage. *)

  val texture_format : texture -> texture_format
  val texture_mip_levels : texture -> int

  val texture_size : ?mip_level:int -> texture -> int * int
  (** Return the size in pixels of a level. The index defaults to zero. *)

  val texture_region :
    ?mip_level:int -> ?rect:Rect.t -> texture -> texture_region
  (** Describe a rectangle in a texture level. The index defaults to zero. If
      you omit [rect], select the whole level. Copy, blit, and download calls
      check the region before recording GPU work. *)

  val release_texture : texture -> unit
  (** Release the texture. End any render pass that uses it as its target and
      destroy any custom render states that sample it first. SDL keeps already
      recorded commands valid. Calling this again on a released texture does
      nothing. Do not call this on a borrowed texture. *)

  val create_sampler :
    ?max_mip_level:int ->
    ?mipmap_filter:sampler_filter ->
    ?address_u:sampler_address ->
    ?address_v:sampler_address ->
    ?address_w:sampler_address ->
    device ->
    filter:sampler_filter ->
    sampler
  (** Create a sampler. Within a mip level, [Nearest] reads the closest pixel
      and [Linear] blends nearby pixels. By default, [mipmap_filter] is
      [Nearest]. Use [Linear] to blend between mip levels instead. The maximum
      mip level index is in [0, 14] and defaults to zero. Address modes default
      to [Clamp_to_edge]. A 2D texture uses only the U and V axes. *)

  val release_sampler : sampler -> unit
  (** Release the sampler. Destroy any custom render states that use it first.
      SDL keeps already recorded commands valid. Calling this again on a
      released sampler does nothing. *)

  val acquire_command_buffer : device -> command_buffer
  (** Start recording GPU work. Submit or cancel the buffer when finished. *)

  val push_uniform_data :
    command_buffer ->
    stage:'stage shader_stage ->
    slot:int ->
    byte_buffer ->
    unit
  (** Copy values that stay constant for a draw to a uniform slot from 0 to 3.
      The buffer's length must be 4 to 4096 bytes and a multiple of four. Pack
      the data to match the shader's block in [std140] layout. The binding does
      not inspect the layout.

      Call this before or during a render pass. The data applies to subsequent
      draws in this command buffer until you replace it in the same slot and
      stage. [blit_texture] and [generate_mipmaps] invalidate fragment slot
      zero. You can reuse the bigarray as soon as this call returns. *)

  val submit_command_buffer : command_buffer -> unit
  (** Queue the recorded work and present any acquired window image. End any
      open pass first. Once SDL receives the buffer, the binding closes it even
      if SDL reports an error. *)

  val submit_and_acquire_fence : command_buffer -> fence
  (** Submit and return a fence for the work. The same rules apply as for
      [submit_command_buffer]. Release the fence when you no longer need it. *)

  val cancel_command_buffer : command_buffer -> unit
  (** Discard recorded work. End any open pass first. If the buffer holds a
      window image, submit it instead. Calling this on a closed buffer does
      nothing. *)

  val fence_signaled : fence -> bool
  (** Return [true] if the GPU finished the work for this fence. Call
      [wait_fence] before reading downloads from that work. Some drivers finish
      the copy into the download buffer during the wait. *)

  val wait_fence : fence -> unit
  (** Wait for the GPU to finish the work for this fence. This makes the
      downloads in its submission ready to read, even after fence release. *)

  val release_fence : fence -> unit
  (** Release the fence. Calling this again on a released fence does nothing. *)

  val begin_copy_pass : command_buffer -> copy_pass
  (** Start a pass for uploads, downloads, and copies. End any open pass on the
      command buffer first. *)

  val upload_to_buffer :
    ?src_offset:int ->
    ?dst_offset:int ->
    ?cycle:bool ->
    copy_pass ->
    src:upload_buffer ->
    dst:'kind buffer ->
    size:int ->
    unit
  (** Record a copy from the written bytes in [src] to [dst]. Both buffers must
      belong to the pass's device. Offsets default to zero. Each offset and the
      positive byte size must be a multiple of four.

      With [cycle:true], replace the whole destination. SDL can use separate
      storage if a recorded command still uses the previous bytes. If you cancel
      a buffer with a cycling upload, upload again before drawing. Without
      cycling, the copy updates the existing storage in GPU command order. *)

  val copy_buffer :
    ?src_offset:int ->
    ?dst_offset:int ->
    copy_pass ->
    src:'source buffer ->
    dst:'destination buffer ->
    size:int ->
    unit
  (** Copy between distinct GPU buffers on the copy pass's device. Offsets
      default to zero. Offsets and size must be multiples of four bytes. The
      size must be positive and the ranges must fit both buffers. The copy
      leaves other bytes unchanged. Later commands can use the result. *)

  val upload_to_texture :
    ?src_offset:int ->
    ?pitch:int ->
    ?cycle:bool ->
    ?mip_level:int ->
    ?rect:Rect.t ->
    copy_pass ->
    src:upload_buffer ->
    dst:texture ->
    unit
  (** Replace pixels in [dst] without converting their format. The mip level
      defaults to zero. [rect] is in pixels relative to that level. It must have
      positive size and fit inside the level. Omit it to replace the whole
      level. Pixels outside the rectangle stay unchanged.

      [src_offset] is a byte offset to the first source pixel. It defaults to
      zero. Align it to four bytes and to the pixel size. [pitch] is the byte
      distance between source rows. It defaults to a tightly packed row of the
      rectangle. It must cover one row, be a multiple of the pixel size, and fit
      a signed 32-bit integer. All copied pixels must fit in the written bytes
      of [src]. No padding is needed after the last row. Both resources must
      belong to the pass's device.

      Cycling requires a whole one-level destination. SDL can use separate
      storage when [cycle] is true. If you cancel a cycling upload, initialize
      the texture again before reading it. *)

  val copy_texture :
    ?cycle:bool -> copy_pass -> src:texture_region -> dst:texture_region -> unit
  (** Copy pixels without scaling or conversion. Use two distinct textures on
      the pass's device. The regions must fit their levels and have the same
      size and pixel format. Cycling requires a whole one-level destination. If
      you cancel a cycling copy, initialize the destination again before reading
      it. *)

  val download_from_buffer :
    ?src_offset:int ->
    ?dst_offset:int ->
    copy_pass ->
    src:'kind buffer ->
    dst:download_buffer ->
    size:int ->
    unit
  (** Record a copy from a vertex or index buffer into [dst]. Both buffers must
      belong to the pass's device. Use initialized source bytes. The offsets
      default to zero. The offsets and the positive byte size must be multiples
      of four. The copy must fit both buffers.

      You can reuse [dst] after a successful wait or cancellation. Recording a
      new download replaces the previous result, even if you cancel the new
      commands. Use separate download buffers for concurrent downloads. *)

  val download_from_texture :
    ?dst_offset:int ->
    ?pitch:int ->
    copy_pass ->
    src:texture_region ->
    dst:download_buffer ->
    unit
  (** Record a copy of an initialized texture region into [dst]. Both resources
      must belong to the pass's device. The copy keeps the source pixel format.
      The byte offset defaults to zero. Align it to both four bytes and the
      pixel size.

      The pitch is in bytes and defaults to the number of bytes in a row. It
      must cover one row and be a multiple of the pixel size. Leave room in
      [dst] for [offset + pitch * height] bytes, including any final padding.
      Very large pitches that exceed the native row or footprint limits raise
      [Invalid_argument]. A pitch aligned to 256 bytes and an offset aligned to
      512 bytes avoid a temporary copy on Direct3D 12.

      The same wait, cancellation, and reuse rules apply as for
      [download_from_buffer]. *)

  val end_copy_pass : copy_pass -> unit
  (** End the copy pass. Calling this again on an ended pass does nothing. *)

  val generate_mipmaps : command_buffer -> texture -> unit
  (** Record generation of all smaller levels from level zero. The texture must
      have [Sampled_color_target] usage and at least two levels. It must belong
      to the command buffer's device and cannot be borrowed.

      Initialize all pixels of level zero before this operation. Generation
      keeps level zero unchanged and replaces every smaller level with a
      filtered image. End any pass on the buffer and any render pass on the
      device first. You can draw with the new levels later in the same buffer.

      On Vulkan and Direct3D 12, SDL 3.4.20 cannot generate a chain if either
      base dimension shifts to zero at the last level. Use fewer levels for such
      a texture. The binding rejects this case before recording work.

      This call invalidates fragment uniform slot zero. Push the slot data again
      before drawing with a pipeline that uses it. *)

  val blit_texture :
    ?filter:sampler_filter ->
    ?flip:Surface.flip ->
    ?cycle:bool ->
    command_buffer ->
    src:texture_region ->
    dst:texture_region ->
    load:load_op ->
    unit
  (** Scale a source region into a destination region. SDL can also convert the
      pixel format. The filter defaults to [Nearest]. The source must support
      sampling. The destination must support color targets. Use distinct
      textures from the command buffer's device. End any pass on the buffer and
      any render pass on the device before blitting.

      If [load] is [Clear], SDL clears the whole destination level first.
      Cycling needs [Dont_care] and a whole one-level destination. If you cancel
      a cycling blit, initialize the destination before reading it. Neither
      selected level can shift a base dimension down to zero. Use a copy instead
      for such levels if the rectangles and formats match.

      This call invalidates fragment uniform slot zero. Push the slot data again
      before drawing with a pipeline that uses it. *)

  val begin_render_pass :
    ?mip_level:int ->
    ?store:store_op ->
    ?cycle:bool ->
    command_buffer ->
    target:texture ->
    load:load_op ->
    render_pass
  (** Start drawing to one color target on the command buffer's device. The
      texture must support color targets. The level defaults to zero and [store]
      defaults to [Store]. End any pass on the buffer and any render pass on the
      device first. The pass keeps the target open until you end it. Do not
      sample the target in the same pass, even at another level.

      Cycling needs a one-level texture and either [Clear] or [Dont_care]. If
      you cancel a cycling pass, initialize the texture before reading it. SDL
      cannot render a level if either base dimension shifts to zero at that
      level. *)

  val begin_swapchain_render_pass :
    command_buffer -> swapchain -> clear:Color.t -> render_pass option
  (** Wait for a window image and start a pass that clears it. End any pass on
      the buffer and any render pass on the device first. The claim and buffer
      must belong to the same device. If this returns [None], no image was
      available and you can still cancel the buffer.

      If this returns a pass, end the pass before submitting the buffer. The
      claim stays busy until submission. Do not acquire another image in the
      same buffer. If an SDL call fails here, the binding closes the buffer
      before raising [Error]. It cancels the buffer if no image was acquired.
      Otherwise, it submits the buffer to return the image to SDL. *)

  val render_pass_size : render_pass -> int * int
  (** Return the target width and height in pixels. *)

  val set_viewport : render_pass -> Frect.t option -> unit
  (** Map drawing coordinates to a rectangle in target pixels. Pass a positive
      size and finite coordinates inside the target. [None] resets the viewport
      to the full target. This does not change the scissor. *)

  val set_scissor : render_pass -> Rect.t option -> unit
  (** Clip draws to a rectangle in target pixels, not relative to the viewport.
      The rectangle must have positive size and fit the target. [None] removes
      the extra clip. Neither setting affects the pass's clear operation. *)

  val bind_graphics_pipeline : render_pass -> graphics_pipeline -> unit
  (** Bind a live pipeline that matches the pass's device, ordered color
      formats, sample count, and depth target, if present. Bind the vertex data,
      samplers, and storage buffers that the pipeline needs after each call.
      Uniform data stays in the command buffer. *)

  val bind_samplers :
    ?first_slot:int ->
    render_pass ->
    stage:'stage shader_stage ->
    (texture * sampler) array ->
    unit
  (** Bind texture and sampler pairs to consecutive slots of the current
      pipeline's shader. [first_slot] defaults to zero. The range must fit the
      sampler count for that stage. The resources must belong to the pass's
      device. The textures must support sampling and cannot be an active color
      target or resolve destination. An empty array does nothing. *)

  val bind_vertex_buffer :
    ?slot:int -> ?offset:int -> render_pass -> vertex buffer -> unit
  (** Select a buffer for one slot of the current pipeline. The slot and byte
      offset default to zero. The buffer must belong to the pass's device. The
      offset must be a multiple of four and leave room for at least one element.
      Rebind the buffer after changing the pipeline. The next draw resolves all
      selected buffers against their current GPU storage. *)

  val bind_vertex_buffers :
    ?first_slot:int -> render_pass -> (vertex buffer * int) array -> unit
  (** Bind consecutive slots, starting at [first_slot] (zero by default). Each
      pair contains a buffer and its byte offset. The same rules apply as for
      [bind_vertex_buffer]. The binding copies the pairs. It does not retain the
      array. An empty array leaves the bindings unchanged. *)

  val bind_index_buffer : ?offset:int -> render_pass -> index buffer -> unit
  (** Select indices for later draws in this pass. The buffer must belong to the
      pass's device. The byte offset defaults to zero and must be a multiple of
      the index width. Leave room for at least one index. *)

  val draw_primitives : ?instances:int -> render_pass -> vertices:int -> unit
  (** Draw with the pipeline bound to this pass. Counts must be positive and no
      greater than [4_294_967_295]. The instance count defaults to 1. Vertex and
      instance indices start at 0. Bind a live buffer for each slot of the
      pipeline. Each buffer must fit the requested vertices or instances for its
      input rate. Push data for each declared uniform slot and bind each
      declared sampler slot before drawing. The resources must still be live. *)

  val draw_indexed_primitives :
    ?instances:int -> ?first_index:int -> render_pass -> indices:int -> unit
  (** Draw with the current pipeline and index buffer. The index and instance
      counts have the same limits as in [draw_primitives]. [first_index] is
      relative to the bound index buffer offset and defaults to zero. The index
      range must fit in the buffer. Each index must fit in every per-vertex
      slot. The binding does not inspect the index values. Per-instance slots
      must fit the instance count. The same resource rules apply as for
      [draw_primitives]. *)

  val end_render_pass : render_pass -> unit
  (** End the pass. Calling this again on an ended pass does nothing. *)

  val clear_and_present : swapchain -> Color.t -> bool
  (** Wait for a window image, clear it to the given color, and submit it for
      presentation. End any render pass on the device first. Return [false] if
      no image can be acquired, for example if the window is minimized. No
      commands or image handles escape this call. *)

  module Depth : sig
    (** Optional depth testing for a pass with one color target. A depth target
        stores a depth value for each pixel. *)

    type target

    type format = D16_unorm | D24_unorm | D32_float

    type test =
      | Disabled  (** Skip the comparison with stored depth and do not write. *)
      | Never
      | Less
      | Equal
      | Less_equal
      | Greater
      | Not_equal
      | Greater_equal
      | Always

    type load =
      | Load  (** Keep the depth values stored by an earlier pass. *)
      | Clear of float  (** Set all depths to a finite value from 0 to 1. *)
      | Dont_care  (** Leave the initial depth values undefined. *)

    type window_pass =
      | No_image
      | Pass of render_pass
      | Resize_depth of int * int  (** Required depth target size in pixels. *)

    val supports_format : device -> format -> bool
    (** Test support for this depth format on the device. SDL guarantees
        [D16_unorm]. Check support before using [D24_unorm] or [D32_float]. *)

    val create_target : device -> format:format -> w:int -> h:int -> target
    (** Allocate a 2D depth target with one level and one sample per pixel.
        Width and height must be in [1, 16384]. Initialize it in a pass before
        you load it. The target cannot be sampled as a texture. *)

    val target_format : target -> format

    val target_size : target -> int * int

    val release_target : target -> unit
    (** Release the target before destroying its device. End any pass that uses
        it first. Already recorded commands stay valid. Releasing a closed
        target does nothing. *)

    val create_graphics_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      ?test:test ->
      ?write:bool ->
      device ->
      format:texture_format ->
      depth_format:format ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Like {!Gpu.create_graphics_pipeline}, for a pass with both formats. The
        default test is [Less]: draw when incoming depth is less than stored
        depth. Depth writes default to on unless the test is [Disabled]. With
        [Disabled], draw an overlay in the same pass without reading or writing
        depth. *)

    val create_swapchain_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      ?test:test ->
      ?write:bool ->
      swapchain ->
      depth_format:format ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Like [create_graphics_pipeline], using the claim's color format. *)

    val begin_render_pass :
      ?mip_level:int ->
      ?store:store_op ->
      ?cycle:bool ->
      ?depth_load:load ->
      ?depth_store:store_op ->
      command_buffer ->
      target:texture ->
      load:load_op ->
      depth:target ->
      render_pass
    (** Like {!Gpu.begin_render_pass}, with an extra depth target from the
        command buffer's device. Its size must match the selected color level.
        Both targets stay open until the pass ends. Depth defaults to [Clear 1.]
        and [Discard]. Pass [~depth_store:Store] before loading the result in
        another pass. [cycle] applies only to the color target. *)

    val begin_swapchain_render_pass :
      ?depth_load:load ->
      ?depth_store:store_op ->
      command_buffer ->
      swapchain ->
      clear:Color.t ->
      depth:target ->
      window_pass
    (** Wait for a window image. The depth target must belong to the claim's
        device. On [Pass pass], end the pass and submit the buffer. On
        [No_image], the buffer stays open and you can cancel it. If the image
        size differs from the depth target, clear the window image with [clear],
        submit the buffer, and return [Resize_depth (w, h)]. Allocate a matching
        depth target before the next frame. The depth load and store defaults
        match [begin_render_pass]. Errors from image acquisition or pass setup
        consume the buffer, as in {!Gpu.begin_swapchain_render_pass}. *)
  end

  module Multisample : sig
    (** Draw with several coverage samples per pixel for smoother edges. At the
        end of the pass, combine them into a texture or a window image. *)

    type samples = Two | Four | Eight

    type target
    (** A color target with an optional depth target of the same size and sample
        count. It is separate from [texture] and [Depth.target]. *)

    type window_pass =
      | No_image
      | Pass of render_pass
      | Recreate_target of { w : int; h : int; format : texture_format }
          (** Required target size in pixels and color format. *)

    val supports_color_format :
      device -> format:texture_format -> samples:samples -> bool
    (** Test whether the device supports the sample count on this color format
        for use as a render target. *)

    val supports_depth_format :
      device -> format:Depth.format -> samples:samples -> bool
    (** Test whether the device supports the sample count on this depth format
        for use as a render target. *)

    val create_target :
      ?depth_format:Depth.format ->
      device ->
      format:texture_format ->
      samples:samples ->
      w:int ->
      h:int ->
      target
    (** Create a target with one mip level. Width and height must be in
        [1, 16384]. If a format or sample count is unsupported, raise [Error]
        instead of silently lowering the sample count. *)

    val target_size : target -> int * int

    val target_depth_format : target -> Depth.format option

    val release_target : target -> unit
    (** Release the color and depth storage. End a pass that uses this target
        first. Recorded commands stay valid. Releasing a closed target does
        nothing. *)

    val create_graphics_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      ?test:Depth.test ->
      ?write:bool ->
      target ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Use the target's device, formats, and sample count. With a depth buffer,
        the default test and write rules match
        {!Depth.create_graphics_pipeline}. Do not specify [test] or [write]
        without a depth buffer. The pipeline does not keep the target open and
        can use any matching target. *)

    val begin_render_pass :
      ?clear_depth:float ->
      command_buffer ->
      target:target ->
      resolve:texture ->
      clear:Color.t ->
      render_pass
    (** Clear the color and optional depth storage. Depth defaults to [1.]. If
        you pass [clear_depth], the target needs depth and the value must be
        finite and in [0, 1]. At the end of the pass, combine color samples into
        level zero of [resolve] and discard the multisample contents. Both
        targets must use the command buffer's device. The resolve texture needs
        color-target usage and must match the target's size and color format.
        End the pass before releasing either target or sampling the resolve
        texture. *)

    val begin_swapchain_render_pass :
      ?clear_depth:float ->
      command_buffer ->
      swapchain ->
      target:target ->
      clear:Color.t ->
      window_pass
    (** Wait for a window image and use it as the resolve destination. The
        target must belong to the claim's device. The depth clear follows the
        rules of [begin_render_pass]. On [Pass pass], end the pass and submit
        the buffer. On [No_image], the buffer stays open and you can cancel it.

        If the image size or format differs from the target, clear the window
        image, submit the buffer, and return [Recreate_target]. Use the reported
        size and format to replace the target before the next frame. Rebuild the
        pipeline if its color format changes. An SDL failure during image
        acquisition or pass setup consumes the buffer, as in
        {!Gpu.begin_swapchain_render_pass}. *)
  end

  module Stencil : sig
    (** Stencil tests use an 8-bit value per pixel to control where a draw
        writes color. These targets can also hold depth values. *)

    type target

    type format = D24_unorm_s8_uint | D32_float_s8_uint

    type comparison =
      | Never
      | Less
      | Equal
      | Less_equal
      | Greater
      | Not_equal
      | Greater_equal
      | Always

    type operation =
      | Keep
      | Zero
      | Replace  (** Write the current reference value. *)
      | Increment_clamp
      | Decrement_clamp
      | Invert
      | Increment_wrap
      | Decrement_wrap

    type face

    type state

    type load =
      | Load  (** Keep stencil values stored by an earlier pass. *)
      | Clear of int  (** Set every stencil value to an integer in [0, 255]. *)
      | Dont_care  (** Leave the initial stencil values undefined. *)

    type window_pass =
      | No_image
      | Pass of render_pass
      | Resize_stencil of int * int  (** Required target size in pixels. *)

    val face :
      ?fail:operation ->
      ?depth_fail:operation ->
      ?pass:operation ->
      comparison ->
      face
    (** Compare the reference with the stored value after masking both with the
        comparison mask. Select the operation for stencil failure, depth failure
        after stencil success, and success of both tests. All three operations
        default to [Keep]. *)

    val state :
      ?back:face -> ?compare_mask:int -> ?write_mask:int -> face -> state
    (** Configure the front face. The back face defaults to the same settings.
        The two masks select the bits used for comparisons and writes. Both
        default to 255 and must be in [0, 255]. *)

    val supports_format : device -> format -> bool
    (** Test support on the device. At least one of the two formats is available
        on an SDL GPU device. *)

    val create_target : device -> format:format -> w:int -> h:int -> target
    (** Allocate a combined depth and stencil target. It has one mip level and
        one sample per pixel. Width and height must be in [1, 16384]. *)

    val target_format : target -> format

    val target_size : target -> int * int

    val release_target : target -> unit
    (** End any pass that uses the target before releasing it. Recorded commands
        remain valid. Releasing a closed target does nothing. *)

    val create_graphics_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      ?depth_test:Depth.test ->
      ?depth_write:bool ->
      ?stencil:state ->
      device ->
      format:texture_format ->
      stencil_format:format ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Use this pipeline with a pass that has the matching color and stencil
        formats. Depth and stencil tests are off by default. Pass [stencil] to
        enable the stencil test. If you enable a depth test, depth writes
        default to on. To write only the stencil mask, use an empty color write
        mask. *)

    val create_swapchain_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      ?depth_test:Depth.test ->
      ?depth_write:bool ->
      ?stencil:state ->
      swapchain ->
      stencil_format:format ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Like [create_graphics_pipeline], using the claim's color format. *)

    val begin_render_pass :
      ?mip_level:int ->
      ?store:store_op ->
      ?cycle:bool ->
      ?depth_load:Depth.load ->
      ?depth_store:store_op ->
      ?stencil_load:load ->
      ?stencil_store:store_op ->
      command_buffer ->
      target:texture ->
      load:load_op ->
      stencil:target ->
      render_pass
    (** Begin a color pass with a depth and stencil target. The target must
        match the color level's size and belong to the same device. By default
        clear depth to 1 and stencil to 0, then discard both at the end of the
        pass. Load only values stored in an earlier pass. [cycle] applies only
        to the color target. *)

    val begin_swapchain_render_pass :
      ?depth_load:Depth.load ->
      ?depth_store:store_op ->
      ?stencil_load:load ->
      ?stencil_store:store_op ->
      command_buffer ->
      swapchain ->
      clear:Color.t ->
      stencil:target ->
      window_pass
    (** Wait for a window image, as in {!Depth.begin_swapchain_render_pass}. If
        the target does not match the image size, clear the image, submit the
        command buffer, and return [Resize_stencil]. End and submit a returned
        pass. On [No_image], the buffer stays open and you can cancel it. *)

    val set_reference : render_pass -> int -> unit
    (** Set the reference value for subsequent draws in a pass with a stencil
        target. The value defaults to 0 at the start of a pass and must be in
        [0, 255]. *)

    module Multisample : sig
      (** Combine a stencil mask with multisample anti-aliasing. The pass
          resolves color into a texture or window image. *)

      type target
      (** A color target and a matching depth and stencil target. *)

      val supports_format :
        device -> format:format -> samples:Multisample.samples -> bool
      (** Test support for the stencil format and sample count. Check the color
          format separately with {!Gpu.Multisample.supports_color_format}. *)

      val create_target :
        device ->
        format:texture_format ->
        stencil_format:format ->
        samples:Multisample.samples ->
        w:int ->
        h:int ->
        target
      (** Allocate color, depth, and stencil storage with the same size and
          sample count. Width and height must be in [1, 16384]. *)

      val target_size : target -> int * int

      val target_format : target -> format
      (** Return the target's stencil format. *)

      val release_target : target -> unit
      (** End any pass using the target first. Already recorded commands stay
          valid. Releasing a closed target does nothing. *)

      val create_graphics_pipeline :
        ?vertex_layout:vertex_layout ->
        ?vertex_layouts:vertex_buffer_layout list ->
        ?blend:Blend.t ->
        ?color_write_mask:color_component list ->
        ?depth_test:Depth.test ->
        ?depth_write:bool ->
        ?stencil:state ->
        target ->
        vertex:vertex shader ->
        fragment:fragment shader ->
        primitive:primitive ->
        graphics_pipeline
      (** Use the target's formats and sample count. The depth and stencil
          settings work as in {!Stencil.create_graphics_pipeline}. The pipeline
          does not keep the target open. *)

      val begin_render_pass :
        ?clear_depth:float ->
        ?clear_stencil:int ->
        command_buffer ->
        target:target ->
        resolve:texture ->
        clear:Color.t ->
        render_pass
      (** Like {!Gpu.Multisample.begin_render_pass}, with depth and stencil
          cleared to [1.] and [0] by default. Pass a finite depth in [0, 1] and
          a stencil value in [0, 255]. Use {!Stencil.set_reference} during the
          pass. Only the resolved color stays available after the pass. *)

      val begin_swapchain_render_pass :
        ?clear_depth:float ->
        ?clear_stencil:int ->
        command_buffer ->
        swapchain ->
        target:target ->
        clear:Color.t ->
        Multisample.window_pass
      (** Like {!Gpu.Multisample.begin_swapchain_render_pass}, with the same
          depth and stencil clears as [begin_render_pass]. *)
    end
  end

  module Color_targets : sig
    (** Draw to up to four textures in one single-sample pass. The order of
        the targets matches the fragment shader's output locations. *)

    type output

    type target

    type depth_state

    type depth_target

    val output :
      ?blend:Blend.t ->
      ?color_write_mask:color_component list ->
      texture_format ->
      output
    (** Configure the format, blending, and writable channels for one shader
        output. Without options, draws replace all channels. *)

    val target :
      ?mip_level:int ->
      ?store:store_op ->
      ?cycle:bool ->
      texture ->
      load:load_op ->
      target
    (** Select a color texture and level. Level zero and [Store] are the
        defaults. Cycling is off by default. To cycle, use a one-level texture
        and a load operation other than [Load]. *)

    val depth_state :
      ?test:Depth.test -> ?write:bool -> Depth.format -> depth_state
    (** Configure depth testing and writes, as in
        {!Depth.create_graphics_pipeline}. *)

    val stencil_state :
      ?depth_test:Depth.test ->
      ?depth_write:bool ->
      ?stencil:Stencil.state ->
      Stencil.format ->
      depth_state
    (** Configure a combined depth and stencil target, as in
        {!Stencil.create_graphics_pipeline}. *)

    val depth_target :
      ?load:Depth.load -> ?store:store_op -> Depth.target -> depth_target
    (** Attach a depth target. Clear it to [1.] and discard it by default. *)

    val stencil_target :
      ?depth_load:Depth.load ->
      ?depth_store:store_op ->
      ?stencil_load:Stencil.load ->
      ?stencil_store:store_op ->
      Stencil.target ->
      depth_target
    (** Attach a combined depth and stencil target. By default clear depth to
        [1.] and stencil to [0], then discard both. *)

    val create_graphics_pipeline :
      ?vertex_layout:vertex_layout ->
      ?vertex_layouts:vertex_buffer_layout list ->
      ?depth:depth_state ->
      device ->
      outputs:output list ->
      vertex:vertex shader ->
      fragment:fragment shader ->
      primitive:primitive ->
      graphics_pipeline
    (** Create a pipeline for one to four outputs in location order. The shaders
        must belong to the device. Without [depth], the pipeline needs a pass
        with no depth or stencil target. *)

    val begin_render_pass :
      ?depth:depth_target ->
      command_buffer ->
      targets:target list ->
      render_pass
    (** Start a pass with one to four distinct color textures from the command
        buffer's device. All selected levels and any depth or stencil target
        must have the same size. End the pass before releasing its targets or
        sampling any of its color textures. The bound pipeline must match the
        number, order, and formats of the targets. *)
  end

  module Compute : sig
    (** Run a compute shader on GPU storage buffers. A dispatch starts and ends
        its own compute pass so later commands can use the result. *)

    type storage

    type indirect_dispatch
    (** Buffer data that supplies the workgroup counts for a dispatch. *)

    type pipeline

    type write_binding = { buffer : storage buffer; cycle : bool }
    (** If [cycle] is true, SDL can select new storage for the buffer. Do not
        rely on its old contents. Write any bytes that later commands read. *)

    val create_buffer : device -> size:int -> storage buffer
    (** Allocate a buffer for compute reads and writes. Use the same byte-size
        rules as {!Gpu.create_vertex_buffer}. Use ordinary GPU copy passes to
        upload or download its bytes. Release it with {!Gpu.release_buffer}. *)

    val create_indirect_buffer : device -> size:int -> indirect_dispatch buffer
    (** Allocate a buffer for one or more dispatch commands. Follow the size
        rules of {!Gpu.create_vertex_buffer} and allocate at least 12 bytes.
        Release it with {!Gpu.release_buffer}. *)

    val indirect_as_storage : indirect_dispatch buffer -> storage buffer
    (** Use the same buffer as storage, for example to write a command in an
        earlier dispatch. Releasing either view closes both. *)

    val create_pipeline :
      device ->
      format:shader_format ->
      ?entrypoint:string ->
      ?read_only_buffers:int ->
      ?read_write_buffers:int ->
      ?uniform_buffers:int ->
      threads:int * int * int ->
      string ->
      pipeline
    (** Create a compute pipeline from compiled code. The entry point defaults
        to ["main"]. Declare the exact buffer counts used in the shader. Each
        storage buffer count is in [0, 8] and the uniform count is in [0, 4].
        All counts default to zero. Do not use textures in this shader.

        [threads] gives the shader's local workgroup size. Pass positive
        dimensions with at most 128 threads in total and at most 64 on the Z
        axis. The binding does not inspect the code. For SPIR-V, bind read-only
        buffers in set 0, read-write buffers in set 1, and uniforms in set 2.
        Use consecutive slots from zero in each set. For other shader formats,
        follow SDL's compute resource layout. *)

    val release_pipeline : pipeline -> unit
    (** Release the pipeline. Recorded dispatches stay valid. Releasing a closed
        pipeline does nothing. *)

    val push_uniform_data : command_buffer -> slot:int -> byte_buffer -> unit
    (** Copy a [std140] block into a compute uniform slot in [0, 3]. Call this
        outside a pass. The block must hold 4 to 4096 bytes in a multiple of
        four. It stays active until another call replaces it in this command
        buffer. Graphics uniform slots are separate. *)

    val dispatch :
      command_buffer ->
      pipeline ->
      reads:storage buffer array ->
      writes:write_binding array ->
      groups:int * int * int ->
      unit
    (** Record one dispatch outside any pass. Pass all declared storage buffers
        in slot order and push data for each declared uniform slot first. The
        pipeline and buffers must belong to the command buffer's device. A
        writable buffer cannot also appear in [reads] or another write slot.
        Each group count is in [1, 65535]. The shader must keep its accesses
        inside the buffers and synchronize accesses within the dispatch. *)

    val dispatch_indirect :
      ?offset:int ->
      command_buffer ->
      pipeline ->
      reads:storage buffer array ->
      writes:write_binding array ->
      args:indirect_dispatch buffer ->
      unit
    (** Like [dispatch], but read the group counts from [args]. The byte offset
        defaults to zero and must be a multiple of four. At that offset, store
        three consecutive native-endian unsigned 32-bit counts in X, Y, Z order.
        Every count must be in [1, 65535]. The binding checks the range of
        bytes, not their contents. Initialize the command before dispatch. Do
        not also bind [args] in [reads] or [writes]. *)

    module Images : sig
      (** Read and write 2D textures in compute passes. Use separate textures
          for reading and writing within a dispatch. *)

      type readable

      type sampleable

      type 'kind image

      type _ usage =
        | Storage : readable usage
            (** Read or write in different compute passes. Cannot be sampled. *)
        | Sampled_output : sampleable usage
            (** Write in compute and sample in a later graphics pass. *)

      type image_write

      type pipeline

      val supports_format :
        device -> format:texture_format -> usage:'kind usage -> bool
      (** Test support for the format and usage on the device. *)

      val create :
        device ->
        format:texture_format ->
        usage:'kind usage ->
        w:int ->
        h:int ->
        'kind image
      (** Create a single-level, single-sample image. Width and height must be
          in [1, 16384]. Initialize the image before reading its pixels. *)

      val as_texture : 'kind image -> texture
      (** Use the same handle in copies, readback, and, for [Sampled_output],
          graphics sampling. This is not a color target. Release it with
          {!Gpu.release_texture}. That call closes both views. *)

      val write : ?cycle:bool -> 'kind image -> image_write
      (** Select an image for a write-only shader slot. Cycling defaults to off.
          If enabled, write any pixels that later passes read. *)

      val create_pipeline :
        device ->
        format:shader_format ->
        ?entrypoint:string ->
        ?read_only_images:int ->
        ?write_only_images:int ->
        ?read_only_buffers:int ->
        ?read_write_buffers:int ->
        ?uniform_buffers:int ->
        threads:int * int * int ->
        string ->
        pipeline
      (** Like {!Compute.create_pipeline}, with up to eight read-only and eight
          write-only 2D images. Image counts default to zero. Do not declare
          samplers or read from write-only slots. In SPIR-V, put read-only
          images before read-only buffers in set 0 and write-only images before
          read-write buffers in set 1. Uniforms use set 2. *)

      val release_pipeline : pipeline -> unit
      (** Release the pipeline, as in {!Compute.release_pipeline}. *)

      val dispatch :
        command_buffer ->
        pipeline ->
        read_images:readable image array ->
        write_images:image_write array ->
        reads:storage buffer array ->
        writes:write_binding array ->
        groups:int * int * int ->
        unit
      (** Record one compute pass, as in {!Compute.dispatch}. Supply each
          resource array in slot order on the same device. Do not bind one image
          for both reading and writing, or in two write slots. Use
          {!Compute.push_uniform_data} for uniform slots. The shader must keep
          its accesses inside the images and buffers. *)

      val dispatch_indirect :
        ?offset:int ->
        command_buffer ->
        pipeline ->
        read_images:readable image array ->
        write_images:image_write array ->
        reads:storage buffer array ->
        writes:write_binding array ->
        args:indirect_dispatch buffer ->
        unit
      (** Like [dispatch], but read the group counts from [args], as in
          {!Compute.dispatch_indirect}. The image and buffer binding rules are
          the same as for direct dispatch. *)
    end
  end

  module Storage : sig
    (** Read a GPU storage buffer from a vertex or fragment shader. A shared
        buffer can also receive writes from a compute shader. *)

    type shared

    val create_buffer : device -> size:int -> shared buffer
    (** Allocate a buffer for graphics reads and compute reads and writes. Use
        the same byte-size rules as {!Gpu.create_vertex_buffer}. Release it with
        {!Gpu.release_buffer}. *)

    val as_compute : shared buffer -> Compute.storage buffer
    (** Use the same buffer in a compute dispatch without a copy or a new
        handle. Releasing either view closes both. *)

    val create_shader :
      device ->
      stage:'stage shader_stage ->
      format:shader_format ->
      ?entrypoint:string ->
      ?samplers:int ->
      ?uniform_buffers:int ->
      storage_buffers:int ->
      string ->
      'stage shader
    (** Like {!Gpu.create_shader}, with zero to eight read-only storage buffers
        in the declared stage. For SPIR-V put them after the sampler bindings in
        set 0 for a vertex shader or set 2 for a fragment shader. Follow SDL's
        layout for other formats. Do not use storage textures. A fragment shader
        with storage buffers cannot be used in a custom [Renderer] state. *)

    val bind_buffers :
      ?first_slot:int ->
      render_pass ->
      stage:'stage shader_stage ->
      shared buffer array ->
      unit
    (** Select storage buffers for consecutive slots of the bound pipeline. The
        first slot defaults to zero. Supply a live buffer from the pass's device
        for each declared slot before drawing. Rebind them after changing the
        pipeline. The draw reads the current storage, and the shader must keep
        its accesses inside each buffer. *)
  end
end

type +'access texture
(** A texture handle. The type parameter marks how you can use it. *)

module Renderer : sig
  type t

  type gpu_render_state
  (** A custom fragment shader and its inputs for draws on the GPU renderer. *)

  type gpu_draw =
    | Textured
    | Untextured
        (** Whether a draw supplies a renderer texture in sampler slot zero. *)

  type presentation = Stretch | Letterbox | Overscan | Integer_scale

  type geometry_buffer =
    (float, Bigarray.float32_elt, Bigarray.c_layout) Bigarray.Array1.t
  (** A flat buffer of 32-bit floats that you can reuse between draws. *)

  type geometry_indices =
    (int32, Bigarray.int32_elt, Bigarray.c_layout) Bigarray.Array1.t
  (** A flat buffer of zero-based vertex indices. *)

  val drivers : unit -> string list
  (** List the renderer drivers built into SDL, in preference order. You can
      call this without an SDL context and on any thread. A listed driver can
      still fail to start. *)

  val create : ?driver:string -> Window.t -> t
  (** Create a renderer for a window with no renderer or GPU claim. *)

  val create_software : Surface.t -> t
  (** Draw to the surface. Destroy the renderer before locking or destroying
      that surface. *)

  val create_gpu : ?device:Gpu.device -> Window.t -> t
  (** Create a GPU renderer for an unclaimed window. If you pass [device], the
      renderer uses it without taking ownership. Otherwise SDL creates a device
      that the renderer owns. End any low-level render pass on the device before
      drawing with this renderer or making a call that can flush it. *)

  val create_gpu_offscreen : ?device:Gpu.device -> context -> t
  (** Create a GPU renderer without a window. Start SDL with [Video]. Set a
      texture target before drawing, reading pixels, or presenting. The same
      device rules apply as for [create_gpu]. *)

  val destroy : t -> unit
  (** Destroy the renderer. Close its textures, text engines, and custom states
      first. If the renderer owns a GPU device, also release any [Gpu] resources
      you created on it first. *)

  val gpu_device : t -> Gpu.device option
  (** Return [None] for other renderer drivers. For the GPU renderer, return the
      supplied device or a borrowed handle to the renderer's own device. The
      borrowed handle stops working when you destroy its owning renderer. Do not
      pass it to {!Gpu.destroy_device}. *)

  val create_gpu_render_state :
    ?samplers:(Gpu.texture * Gpu.sampler) array ->
    t ->
    draw:gpu_draw ->
    fragment:Gpu.fragment Gpu.shader ->
    gpu_render_state
  (** Create a state for a GPU renderer. The shader and extra sampler pairs must
      belong to its device. The textures must support sampling. The state keeps
      all these resources open, but does not own them. Pass only owned textures,
      not borrowed ones.

      For [Textured], the draw binds its own texture at slot zero. Extra pairs
      start at slot one. For [Untextured], pairs start at slot zero. Declare
      exactly that total sampler count in the fragment shader. For SPIR-V, the
      renderer's vertex shader provides RGBA color at location zero and, for
      textured draws, UV at location one. For other shader formats, match the
      corresponding SDL GPU renderer vertex outputs. The custom shader replaces
      SDL's default fragment color processing. *)

  val set_gpu_render_state : t -> gpu_render_state option -> unit
  (** Use a state for later draws. It must belong to this renderer, match the
      type of draw, and have data in all declared uniform slots. [None] restores
      the default shaders. Clears do not use the state. Already queued draws
      keep their state. *)

  val set_gpu_render_state_fragment_uniforms :
    gpu_render_state -> slot:int -> byte_buffer -> unit
  (** Copy data into a declared fragment uniform slot. Use 4 to 4096 bytes in
      multiples of four. Pack values for the shader's uniform layout. If some
      queued draws use this state, SDL records them with the old data before
      replacing it. Do not change the buffer during the call. If SDL fails to
      add a new slot after another was set, the binding closes the state. *)

  val destroy_gpu_render_state : gpu_render_state -> unit
  (** Stop using this state if it is active and record any draws that still need
      it. Then release the state's references to its resources. Calling this
      again on a destroyed state does nothing. *)

  val name : t -> string
  (** Copy the name of the selected driver. *)

  val max_texture_size : t -> int option
  (** Get the reported limit in pixels for each texture axis. [None] means the
      driver reports no limit. Allocation can still fail below this limit. *)

  val texture_formats : t -> string list
  (** Copy the SDL names of the native texture formats that the driver reports,
      such as ["SDL_PIXELFORMAT_ARGB8888"]. SDL can also convert other formats
      when it uploads a surface. *)

  val output_size : t -> int * int
  (** The default output size in pixels, as reported by SDL. An offscreen GPU
      renderer has no default output and returns [(0, 0)]. If you draw to a
      texture, use [current_output_size]. *)

  val current_output_size : t -> int * int
  (** The size of the current target, adjusted for logical presentation. *)

  val set_vsync : t -> bool -> unit

  val vsync : t -> int
  (** Get the vertical refresh interval. [0] means disabled, [-1] means
      adaptive, and positive values count display refreshes per presentation. *)

  val set_target : t -> [ `Target ] texture option -> unit
  (** Draw to a texture that belongs to this renderer. Pass [None] to restore
      the window or surface, or leave an offscreen renderer without a target. *)

  val set_logical_presentation : t -> (int * int * presentation) option -> unit
  (** Set a virtual width and height for the current target. Pass [None] to turn
      off logical presentation for that target. *)

  val logical_presentation_rect : t -> Frect.t
  (** Get the current target's presentation rectangle in output pixels. When
      logical presentation is off, this covers the whole target. *)

  val set_viewport : t -> Rect.t option -> unit
  (** Set the drawing area of the current target. Its top-left becomes the
      drawing origin. Its dimensions must be nonnegative. Pass [None] to use the
      entire target again. *)

  val viewport : t -> Rect.t
  (** Get the current target's drawing area in render units. This also returns
      the effective area when no explicit rectangle is set. *)

  val viewport_is_set : t -> bool
  (** Return true if the current target has an explicit viewport. Use this to
      distinguish a saved rectangle from the automatic viewport. *)

  val set_clip_rect : t -> Rect.t option -> unit
  (** Limit drawing on the current target, without moving its origin. The
      rectangle is relative to the viewport. Its dimensions must be nonnegative.
      Pass [None] to disable this extra clip. *)

  val clip_rect : t -> Rect.t option
  (** Get the current target's clip rectangle, or [None] when it is disabled. An
      enabled empty rectangle is [Some rect], not [None]. *)

  val set_scale : t -> x:float -> y:float -> unit
  (** Set the horizontal and vertical drawing scales on the current target. The
      factors must be finite and positive and keep the view in SDL's coordinate
      range. Pass [1.] on both axes to reset the scale. *)

  val scale : t -> float * float
  (** Get the current target's drawing scale, without logical presentation. *)

  val coordinates_from_window : t -> x:float -> y:float -> float * float
  (** Convert a point from window units to render units for the default target.
      SDL uses pixel density, logical presentation, drawing scale, and viewport.
      The result can lie outside the drawing area. On a software surface
      renderer, use surface pixels instead of window units. *)

  val coordinates_to_window : t -> x:float -> y:float -> float * float
  (** Convert a point from the default target's render units to window units.
      Like [coordinates_from_window], this uses the default target's view even
      when a texture is active. *)

  val set_draw_color : t -> Color.t -> unit
  val set_draw_blend_mode : t -> Blend_mode.t -> unit

  val clear : t -> unit
  (** Clear the entire current target, even if a viewport or clip is set. *)

  val fill_rect : t -> Frect.t -> unit
  val draw_rect : t -> Frect.t -> unit

  val fill_rects : t -> Frect.t array -> unit
  (** Fill all rectangles with the current drawing color in one call to SDL. An
      empty array draws nothing. *)

  val draw_rects : t -> Frect.t array -> unit
  (** Draw the outlines of all rectangles in one call to SDL. An empty array
      draws nothing. *)

  val draw_line : t -> x1:float -> y1:float -> x2:float -> y2:float -> unit

  val draw_geometry :
    ?texture:'access texture * geometry_buffer ->
    ?indices:geometry_indices * int ->
    t ->
    positions:geometry_buffer ->
    colors:geometry_buffer ->
    vertex_count:int ->
    unit
  (** Draw a list of triangles on the main thread. For each of the first
      [vertex_count] vertices, supply a finite [x, y] pair in [positions] and a
      red, green, blue, alpha group in [colors]. Each color component must be
      between 0 and 1, inclusive. Positions use the renderer's current
      coordinate system, including logical presentation.

      Without [indices], each group of three consecutive vertices forms a
      triangle. With [indices:(buffer, count)], use the first [count] indices
      instead. Each index must be nonnegative and less than [vertex_count]. The
      number of vertices or indices that form triangles must be a multiple of
      three. Counts must be nonnegative. If the triangle count is zero, check
      the handles and buffer sizes but draw nothing.

      For a textured draw, pass [texture:(image, uv)] with one [u, v] pair per
      vertex. Both coordinates must be between 0 and 1, inclusive. The pair
      [0, 0] is the top-left corner of the texture and [1, 1] the bottom-right.
      The texture must belong to this renderer. It cannot be locked or be the
      current target.

      Vertex colors replace the renderer's draw color or the texture's color and
      alpha settings. Untextured triangles use the renderer's draw blend mode.
      Textured triangles use the texture's blend mode. They use its scale mode
      on accelerated renderers. The software renderer uses nearest filtering and
      limits coordinate ranges and the size of textured triangles.

      Draw in the given order. Raise [Invalid_argument] for invalid input before
      drawing. An SDL error can occur after SDL queues some triangles. SDL does
      not retain the buffers. Do not change them during the call. *)

  val read_pixels : ?rect:Rect.t -> t -> Surface.t
  (** Copy pixels from the current target on the main thread. The optional
      rectangle uses absolute target pixels, not drawing coordinates. Its
      dimensions must be positive. The read is clipped to the viewport and
      target bounds. Without a rectangle, read the whole visible viewport. The
      drawing clip does not restrict the read.

      Read after drawing and before [present] when the target is the window.
      This call can be slow. Use a texture target with the [vulkan] renderer. An
      empty read or an unsupported read raises [Error].

      On a software surface target, use a format with whole bytes per pixel. A
      copy of an indexed surface has its own palette. The result can outlive the
      renderer and target. Destroy it with {!Surface.destroy} before you quit
      SDL. *)

  val present : t -> unit
  (** Present the frame. For an offscreen GPU renderer, submit the frame to its
      current texture target. Other renderers must use their default target. *)
end

module Texture : sig
  (** An image owned by a renderer. Use that renderer for all draws. Do not draw
      a locked texture or draw a texture into itself. *)

  type t = [ `Static | `Streaming | `Target ] texture
  (** A drawable texture. Use [(tex :> Texture.t)] to store [streaming],
      [target], and other textures together. *)

  type streaming = [ `Streaming ] texture
  type target = [ `Target ] texture
  type scale_mode = Surface.scale_mode = Nearest | Linear
  type flip = Surface.flip = No_flip | Horizontal | Vertical | Both

  type borders = { left : float; right : float; top : float; bottom : float }
  (** Widths of the left and right borders and heights of the top and bottom
      borders, in source pixels. *)

  val of_surface : Renderer.t -> Surface.t -> t
  (** Copy the pixels. You can then destroy the surface. *)

  val of_image_data : Renderer.t -> Image_data.t -> t
  (** Create a static texture from decoded pixels on the main thread. The
      texture does not retain the buffer. Keep its bytes unchanged during the
      call. *)

  val create_streaming : Renderer.t -> w:int -> h:int -> streaming
  (** Create a texture for repeated pixel uploads. Fill it with [update] or
      [with_lock] before you draw it. The dimensions must be positive. The byte
      count [w * h * 4] must fit in a C [int]. *)

  val create_target : Renderer.t -> w:int -> h:int -> target
  (** Create a texture that you can draw to with {!Renderer.set_target}. Clear
      it before you use it. The size limits are the same as for
      [create_streaming]. *)

  val update : ?rect:Rect.t -> streaming -> byte_buffer -> pitch:int -> unit
  (** Copy pixels in red, green, blue, alpha byte order. If you omit [rect],
      update the whole texture. Otherwise, [rect] must have positive dimensions
      and lie inside the texture. The buffer starts at the first pixel of the
      update.

      [pitch] is the byte distance between rows. It must be a multiple of four
      and at least four times the width of the update. The buffer must contain
      at least [pitch * height] bytes, including padding after the last row. The
      byte count must fit in a C [int]. Do not change the buffer during the
      call. SDL does not keep the buffer. *)

  module Locked : sig
    (** Write-only access to one locked rectangle. All operations raise
        [Invalid_argument] after the lock ends. *)

    type t

    val size : t -> int * int
    (** The width and height of the locked rectangle in pixels. *)

    val set_pixel : t -> x:int -> y:int -> Color.t -> unit
    (** Write one pixel. Coordinates start at zero in the locked rectangle. A
        point outside the rectangle raises [Invalid_argument]. *)

    val fill : t -> Color.t -> unit
    (** Set every pixel in the locked rectangle to the given color. *)

    val copy_from : t -> byte_buffer -> pitch:int -> unit
    (** Copy red, green, blue, and alpha bytes into the whole locked rectangle.
        [pitch] is the byte distance between source rows. It must be a multiple
        of four and at least four times the width of the rectangle. The buffer
        must cover all rows. The last row does not need padding. Do not change
        the source buffer during the call. *)
  end

  val with_lock : ?rect:Rect.t -> streaming -> (Locked.t -> 'a) -> 'a
  (** Call the function with write access to the texture. If you omit [rect],
      lock the whole texture. Otherwise, use a rectangle with positive
      dimensions that lies inside the texture. The lock does not preserve the
      old pixels in the rectangle. Any pixel you do not write becomes
      transparent black.

      Run the function on the main thread. Do not lock, update, draw, or destroy
      the same texture during the call. If the function returns or raises, the
      binding unlocks the texture and keeps the pixel writes. If it raises, the
      binding propagates the exception. *)

  val destroy : 'access texture -> unit
  (** Destroy the texture. End any lock on it first. If it is the current
      target, restore the default target first. *)

  val size : 'access texture -> float * float
  val set_scale_mode : 'access texture -> scale_mode -> unit
  val set_blend_mode : 'access texture -> Blend_mode.t -> unit

  val set_color_mod : 'access texture -> Color.t -> unit
  (** For texture copies, multiply each red, green, and blue channel by the
      corresponding value divided by 255. White resets the color. Ignore the
      color's alpha and keep the texture's alpha setting. *)

  val set_alpha_mod : 'access texture -> int -> unit
  (** Multiply the texture's opacity by this value divided by 255. Use a value
      in [0, 255]. This does not change its RGB setting. *)

  val draw :
    ?src:Frect.t -> ?dst:Frect.t -> Renderer.t -> 'access texture -> unit
  (** Draw with the renderer that owns the texture. Do not draw a texture into
      itself. If you omit [src] or [dst], SDL uses the whole texture or
      viewport, respectively. *)

  val draw_sprites :
    Renderer.t ->
    'access texture ->
    positions:Float.Array.t ->
    tints:Color.t array ->
    count:int ->
    unit
  (** Draw [count] copies of the whole texture at its original size, in array
      order. Supply the top-left [x, y] coordinates in consecutive pairs in
      [positions] and one color per copy in [tints]. The colors replace the
      texture's color and alpha settings for these draws only.

      Only the first [2 * count] coordinates and [count] colors are used. A
      count of zero draws nothing. The count must fit both arrays and a C [int].
      The coordinates must fit finite C floats. Do not change the arrays during
      the call. Like [draw], the texture must belong to this renderer and cannot
      be the current target. *)

  val draw_rotated :
    ?src:Frect.t ->
    ?dst:Frect.t ->
    ?flip:flip ->
    ?pivot:float * float ->
    Renderer.t ->
    'access texture ->
    angle:float ->
    unit
  (** Like [draw], but rotate clockwise by [angle] degrees. [pivot] is relative
      to the top-left of the unrotated destination, in destination units. It can
      lie outside the rectangle. The default is the center. Flipping does not
      move the pivot. Destination dimensions must be nonnegative. The software
      renderer skips rotated or flipped copies smaller than one unit on either
      axis. *)

  val draw_affine :
    ?src:Frect.t ->
    Renderer.t ->
    'access texture ->
    origin:float * float ->
    right:float * float ->
    down:float * float ->
    unit
  (** Map the source's top-left, top-right, and bottom-left corners to the given
      points. The fourth corner is [right + down - origin]. All three points are
      absolute positions in the current render coordinates, not offsets. [src]
      defaults to the whole texture. If supplied, it must have positive
      dimensions and lie inside the texture. The software renderer uses nearest
      filtering and limits the size of the resulting triangles. *)

  val draw_tiled :
    ?src:Frect.t ->
    ?dst:Frect.t ->
    ?scale:float ->
    Renderer.t ->
    'access texture ->
    unit
  (** Repeat [src] across [dst], starting at its top-left. The last tiles can be
      partial. [src] defaults to the whole texture. If supplied, it must have
      positive dimensions and lie inside the texture. [dst] defaults to the
      whole viewport. Destination dimensions must be nonnegative. A zero width
      or height draws nothing. [scale] is a finite positive multiplier for the
      tile size and defaults to [1.]. On paths where SDL can queue each tile
      separately, the draw is limited to 1,048,576 tiles. *)

  val draw_nine_slice :
    ?src:Frect.t ->
    ?dst:Frect.t ->
    ?scale:float ->
    Renderer.t ->
    'access texture ->
    borders:borders ->
    unit
  (** Draw a resizable panel from a 3 by 3 grid. Scale each corner by [scale]
      and stretch the edges and center. [src] defaults to the whole texture. If
      supplied, it must have positive dimensions and lie inside the texture.
      [dst] defaults to the whole viewport. The borders must be nonnegative and
      leave a positive center in the source. The destination must fit both pairs
      of borders after SDL scales and rounds each border up. Use a finite
      nonnegative [scale]. The default is [1.]. Passing [0.] has the same
      effect. *)
end

module Sprite_batch : sig
  (** Reusable storage for an ordered batch of sprites from one texture. You can
      create and edit a batch without an SDL context. Do not access the same
      batch from multiple threads or domains at the same time. *)

  type t

  val create : capacity:int -> t
  (** Allocate an empty batch with a fixed capacity. Zero is allowed. *)

  val capacity : t -> int
  val length : t -> int

  val clear : t -> unit
  (** Remove all sprites without freeing the storage. *)

  val add :
    ?tint:Color.t ->
    ?opacity:int ->
    ?angle:float ->
    ?pivot_x:float ->
    ?pivot_y:float ->
    ?flip:Texture.flip ->
    t ->
    src:Rect.t ->
    x:float ->
    y:float ->
    w:float ->
    h:float ->
    unit
  (** Append a sprite. [src] selects a rectangle in texture pixels. Its origin
      must be nonnegative. Its size and the destination size [w, h] must be
      positive. [x, y] is the top-left of the unrotated destination.

      [angle] is clockwise in degrees and defaults to zero. [pivot_x] and
      [pivot_y] are relative to [x, y], in destination units. They default to
      half of [w] and [h], respectively, and can be outside the rectangle.
      [flip] mirrors the source within the sprite and does not move its pivot.

      The default tint is white and the default opacity is 255. [opacity] must
      be in [0, 255]. It multiplies [tint.a]. Both affect the texture's own
      pixel colors and alpha, not its persistent modulation settings.

      Raise [Invalid_argument] if the batch is full or if the source, size,
      pivot, rotation, or opacity is invalid. [draw] checks positions and source
      bounds against the chosen texture. *)

  val positions : t -> Float.Array.t
  (** The stored destination positions as consecutive [x, y] pairs. The array
      length is twice [capacity]. Edit the first [2 * length] entries in place
      to move existing sprites without rebuilding the batch. Do not edit the
      array during a draw. *)

  val set_tint : t -> index:int -> Color.t -> unit
  (** Replace the tint, including its alpha, without changing the sprite's
      opacity or draw order. Raise [Invalid_argument] if the zero-based [index]
      is negative or at least the batch's [length]. *)

  val set_opacity : t -> index:int -> int -> unit
  (** Set the opacity without changing the sprite's tint or draw order. The
      opacity multiplies the tint's alpha and must be between 0 and 255. Raise
      [Invalid_argument] if the opacity or [index] is out of range. *)

  val draw : Renderer.t -> 'access texture -> t -> unit
  (** Draw the sprites on the main thread in insertion order. The texture must
      belong to the renderer. It cannot be locked or be the current render
      target. An empty batch draws nothing. SDL does not retain the batch.

      Each source rectangle must fit inside the texture. Positions and
      transformed corners must fit finite C floats. The software renderer also
      limits coordinates and sizes to its integer and fixed-point ranges. It
      skips rotated or flipped sprites with a destination width or height less
      than one. Raise [Invalid_argument] without drawing if any sprite is
      invalid. If an SDL call raises [Error], earlier sprites can already be
      queued.

      Sprites use the texture's scale and blend modes. Their tint and opacity
      replace its color and alpha modulation for this draw only. Use
      [Blend_mode.Blend] for transparency. *)
end

module Scancode : sig
  (** A physical key position, independent of the keyboard layout. *)

  type t

  val escape : t
  val of_name : string -> t option
  val name : t -> string
  val to_int : t -> int
end

module Keycode : sig
  (** The key as interpreted in the current keyboard layout. *)

  type t

  val name : t -> string
  val to_int32 : t -> int32
end

module Keymod : sig
  type t
  type flag = Shift | Ctrl | Alt | Gui | Caps_lock | Num_lock

  val has : t -> flag -> bool
end

module Keyboard : sig
  val is_pressed : context -> Scancode.t -> bool
  (** Read the keyboard state from the last event pump. *)

  val start_text_input : Window.t -> unit
  val stop_text_input : Window.t -> unit

  val set_text_input_area : ?cursor:int -> Window.t -> Rect.t option -> unit
  (** Tell the system where text input occurs. Use window coordinates, not
      renderer coordinates. [cursor] is a horizontal offset from the area's [x],
      not a text index. It defaults to zero. Pass [None] to clear the area and
      reset the offset. The system can use this area to place suggestions. *)

  val text_input_area : Window.t -> Rect.t * int
  (** Return the rectangle and cursor offset stored by SDL. Both are zero before
      you set an area and after you clear it. *)
end

module Clipboard : sig
  (** Copy and paste plain text. Start SDL with [Video] and call these functions
      on the main thread. *)

  val set_text : context -> string -> unit
  (** Copy valid UTF-8 without NUL bytes to the clipboard. Pass an empty string
      to clear the clipboard. *)

  val get_text : context -> string
  (** Copy clipboard text into an OCaml string. SDL returns an empty string if
      there is no text or if the system returns no data. *)

  val has_text : context -> bool
  (** Ask whether the clipboard contains nonempty text. The contents can change
      before the next read. *)
end

module Mouse : sig
  (** Mouse state, movement, and cursors. Start SDL with [Video] and call these
      functions on the main thread. [is_pressed] can read a saved button state
      on any thread. *)

  type button = Left | Middle | Right | X1 | X2 | Other of int
  type buttons
  type state = { x : float; y : float; buttons : buttons }
  type relative_state = { dx : float; dy : float; buttons : buttons }

  val is_pressed : buttons -> button -> bool

  val state : context -> state
  (** Read the cached position and pressed buttons without pumping events. [x]
      and [y] are relative to the top-left of the window with mouse focus. If no
      window has mouse focus, the coordinates are not tied to a window. *)

  val global_state : context -> state
  (** Ask the system for the current pointer position on the desktop and the
      pressed buttons. This can cost more than [state]. SDL falls back to
      [state] on drivers without a desktop query. *)

  val relative_state : context -> relative_state
  (** Read the pressed buttons and the movement that SDL accumulated since the
      last call. Each call resets that movement. Read it once per frame if other
      code also needs the result. *)

  val set_relative_mode : Window.t -> bool -> unit

  val capture : context -> bool -> unit
  (** Send mouse events to the focused window even when the pointer leaves it.
      Capture does not confine the pointer. Coordinates stay relative to the
      window and can be outside its bounds. Set this to [false] when a drag ends
      or the window loses keyboard focus. SDL can capture automatically while a
      button is down. If the driver does not support explicit capture, this
      function raises [Error]. *)

  val warp_in_window : Window.t -> x:float -> y:float -> unit
  (** Request a pointer move in window coordinates. The coordinates must fit
      finite C floats and the C [int] range. SDL normally queues a motion event
      outside relative mode. Some systems ignore the move. *)

  module Cursor : sig
    type t
    (** An owned cursor. Destroy it before quitting SDL. *)

    type system =
      | Default
      | Text
      | Wait
      | Crosshair
      | Progress
      | Resize_nwse
      | Resize_nesw
      | Resize_ew
      | Resize_ns
      | Move
      | Not_allowed
      | Pointer
      | Resize_nw
      | Resize_n
      | Resize_ne
      | Resize_e
      | Resize_se
      | Resize_s
      | Resize_sw
      | Resize_w

    val create_color : Surface.t -> hot_x:int -> hot_y:int -> t
    (** Create a cursor from a surface. The hot spot is the pixel that points at
        the target. Both offsets must lie inside the surface. Newer SDL versions
        can use hot spot metadata from a loaded cursor image. You can destroy
        the surface after this call. *)

    val create_system : context -> system -> t
    (** Create a cursor in a system style. If the driver cannot create it, raise
        [Error]. *)

    val set : t -> unit
    (** Select this cursor for the application, without changing visibility. *)

    val reset : context -> unit
    (** Select SDL's default cursor. This does not destroy any cursor. *)

    val destroy : t -> unit
    (** Destroy the cursor. If it is active, SDL selects the default cursor. It
        is safe to destroy the same cursor again. *)

    val show : context -> unit
    val hide : context -> unit

    val visible : context -> bool
    (** Read SDL's visibility setting. For example, relative mode can still hide
        a cursor that this setting marks as visible. *)
  end
end

module Touch : sig
  (** Touch device and finger queries. Start SDL with [Video]. *)

  type id
  type finger_id

  type device_type =
    | Direct
    | Indirect_absolute
    | Indirect_relative
    | Other of int

  type finger = { id : finger_id; x : float; y : float; pressure : float }

  val id_to_int64 : id -> int64
  val finger_id_to_int64 : finger_id -> int64

  val devices : context -> id list
  (** List known devices. On some systems, a device only appears after use. *)

  val name : context -> id -> string
  val device_type : context -> id -> device_type

  val fingers : context -> id -> finger list
  (** Copy the active fingers on a device. SDL reports coordinates and pressure
      on a scale of zero to one. Coordinates outside the touch area can lie
      outside that range. *)
end

module Gamepad : sig
  type t
  type id

  type axis =
    | Left_x
    | Left_y
    | Right_x
    | Right_y
    | Left_trigger
    | Right_trigger

  type button =
    | South
    | East
    | West
    | North
    | Back
    | Guide
    | Start
    | Left_stick
    | Right_stick
    | Left_shoulder
    | Right_shoulder
    | Dpad_up
    | Dpad_down
    | Dpad_left
    | Dpad_right
    | Misc1
    | Right_paddle1
    | Left_paddle1
    | Right_paddle2
    | Left_paddle2
    | Touchpad
    | Misc2
    | Misc3
    | Misc4
    | Misc5
    | Misc6

  val id_to_int32 : id -> int32

  val list : context -> id list
  (** List connected gamepads. Start SDL with [Gamepad]. *)

  val name_for_id : context -> id -> string
  (** Read the name before opening a gamepad. *)

  val open_ : context -> id -> t
  (** Open a device from [list] or a [Gamepad_added] event. *)

  val close : t -> unit
  val connected : t -> bool
  val id : t -> id
  val name : t -> string
  val has_axis : t -> axis -> bool
  val has_button : t -> button -> bool

  val axis : t -> axis -> int
  (** Read a value from [-32768] to [32767]. Triggers start at [0]. *)

  val button : t -> button -> bool

  val rumble : t -> low:int -> high:int -> duration_ms:int -> unit
  (** Set vibration on the low and high frequency motors. Each intensity is in
      [0, 65535]. A new effect replaces the old one. Set both intensities to
      zero to stop. Otherwise, use a positive duration in milliseconds. The
      duration must fit an unsigned 32-bit integer. SDL can shorten long
      effects. Keep reading events so SDL can update the effect. Raise [Error]
      if SDL cannot start the effect. *)
end

module Audio : sig
  (** Start SDL with [Audio] to list devices and open streams. *)

  type playback
  type recording
  type 'direction stream
  type t = playback stream
  type format = U8 | S16 | S32 | F32

  type spec = { format : format; channels : int; frequency : int }
  (** A frame contains one sample per channel. [channels] is between 1 and 8.
      [frequency] is the number of frames per second. Multi-byte samples use
      native byte order. *)

  type buffer = byte_buffer

  module Device : sig
    type 'direction id
    (** A device ID can become invalid if the device disconnects. Do not save
        IDs for later runs. *)

    val list_playback : context -> playback id list
    val list_recording : context -> recording id list
    val name : context -> 'direction id -> string
  end

  val open_playback : ?device:playback Device.id -> context -> spec -> t
  (** Open a paused playback stream. The device defaults to the system's
      playback device. [spec] describes the samples that you queue. *)

  val open_recording :
    ?device:recording Device.id -> context -> spec -> recording stream
  (** Open a paused recording stream. The device defaults to the system's
      recording device. SDL converts the recorded samples to [spec]. *)

  val close : 'direction stream -> unit
  (** Close the stream and its device connection. *)

  val pause : 'direction stream -> unit
  val resume : 'direction stream -> unit

  val clear : 'direction stream -> unit
  (** Drop pending data. *)

  val flush : 'direction stream -> unit
  (** Tell SDL to finish converting any buffered input. Use this at the end of
      playback, or after pausing a recording to read the remaining data. *)

  val queued_bytes : t -> int

  val queue : t -> buffer -> unit
  (** Copy samples into the stream. Use [Bigarray.Array1.sub] to queue part of a
      buffer without a slice copy. *)

  val available_bytes : recording stream -> int
  (** Number of converted bytes ready to read. SDL can add more before the next
      call to [read]. *)

  val read : recording stream -> buffer -> int
  (** Copy available data into the buffer without waiting for more samples.
      Return the number of bytes written in whole frames, or zero if none fit or
      none are ready. Leave the rest of the buffer unchanged. You can pass a
      bigarray slice. Its address must be a multiple of the sample size in
      bytes. *)
end

module Event : sig
  type window_change =
    | Close_requested
    | Focus_gained
    | Focus_lost
    | Resized of int * int
    | Pixel_size_changed of int * int
    | Moved of int * int
    | Display_changed of Display.id
    | Shown
    | Hidden
    | Minimized
    | Maximized
    | Restored
    | Display_scale_changed
    | Entered_fullscreen
    | Left_fullscreen
    | Mouse_entered  (** The window gained mouse focus. *)
    | Mouse_left  (** The window lost mouse focus. *)
    | Occluded  (** SDL reports that the window is occluded. *)
    | Exposed of { live_resize : bool }
        (** SDL requests a redraw. [live_resize] is true for a redraw request
            during a live resize. This event does not prove visibility. *)

  type display_change =
    | Connected
    | Disconnected
    | Layout_changed
    | Desktop_mode_changed
    | Current_mode_changed
    | Content_scale_changed

  type touch_change = Down | Up | Motion | Canceled

  type drop_change =
    | Begin
    | File of string
    | Text of string
    | Complete
    | Position of { x : float; y : float }
        (** SDL uses [Begin] and [Complete] to group items in one drop. [File]
            and [Text] hold copies of the path and text. [Position] uses window
            coordinates. *)

  type render_change =
    | Targets_reset  (** Draw the contents of texture targets again. *)
    | Device_reset  (** Destroy and recreate all textures for the renderer. *)
    | Device_lost
        (** Stop drawing with this renderer. SDL cannot recover it. *)

  type audio_device =
    | Playback of Audio.playback Audio.Device.id
    | Recording of Audio.recording Audio.Device.id

  type audio_change = Added | Removed

  type kind =
    | Quit
    | Window of { window : Window.id; change : window_change }
    | Key of {
        window : Window.id;
        scancode : Scancode.t;
        keycode : Keycode.t;
        modifiers : Keymod.t;
        down : bool;
        repeat : bool;
      }
    | Text_input of { window : Window.id; text : string }
    | Text_editing of {
        window : Window.id;
        text : string;
        start : int;
        length : int;
      }
    | Mouse_motion of {
        window : Window.id;
        x : float;
        y : float;
        dx : float;
        dy : float;
        buttons : Mouse.buttons;
      }
    | Mouse_button of {
        window : Window.id;
        button : Mouse.button;
        down : bool;
        clicks : int;
        x : float;
        y : float;
      }
    | Mouse_wheel of {
        window : Window.id;
        x : float;
        y : float;
        flipped : bool;
      }
    | Gamepad_added of Gamepad.id
    | Gamepad_removed of Gamepad.id
    | Gamepad_remapped of Gamepad.id
    | Gamepad_axis of { gamepad : Gamepad.id; axis : Gamepad.axis; value : int }
    | Gamepad_button of {
        gamepad : Gamepad.id;
        button : Gamepad.button;
        down : bool;
      }
    | Display of { display : Display.id; change : display_change }
    | Touch of {
        window : Window.id option;
        device : Touch.id;
        finger : Touch.finger;
        change : touch_change;
        dx : float;
        dy : float;
      }
        (** [window] is [None] when SDL reports no window under the finger. [dx]
            and [dy] use the same scale as the finger's coordinates. *)
    | Drop of { window : Window.id option; change : drop_change }
        (** [window] is [None] when SDL reports no target window. *)
    | Other of int32
    | Render of { window : Window.id option; change : render_change }
        (** [window] is [None] when SDL reports no window ID. The binding does
            not recreate or invalidate handles when it reports this event. *)
    | Audio_device of { device : audio_device; change : audio_change }
        (** SDL sends [Added] for devices it finds at startup too. It can also
            send [Removed] for an open connection, whose ID is not in the device
            lists. Refresh the lists rather than opening a removed ID. These
            events do not close or invalidate stream handles. *)

  type t = { timestamp_ns : int64; kind : kind }

  val poll : context -> t option
  (** Remove the next event from the queue. [None] means the queue is empty.
      Unbound event types keep their SDL type number in [Other]. *)

  val wait_timeout : context -> timeout_ms:int -> t option
  (** Wait on the main thread and remove the next event from the same queue as
      [poll]. Return [None] if the wait ends without an event. Use [Video],
      [Audio], or another subsystem that starts [Events], or start [Events]
      directly. The timeout must be in [0, 2147483647] milliseconds. Zero is a
      poll. Other OCaml threads can run during a positive wait. System
      scheduling can make the wait longer than requested. *)

  val to_render_coordinates : Renderer.t -> t -> t
  (** Convert an event from the renderer's window to render units on the main
      thread. Use the default target's view and leave the original event
      unchanged. Convert positions in mouse motion, mouse buttons, touch, and
      drop position events. Scale mouse and touch movement without moving the
      origin of the movement. Convert normalized touch positions and movement to
      render units. Wheel scroll amounts do not change.

      Return other events unchanged, including events with no matching window.
      Pass the original event, not the result of a previous conversion. *)
end

module Timer : sig
  (** Time calls are safe on any thread. *)

  val ticks_ns : unit -> int64

  val ticks_ms : unit -> int64

  val delay_ns : int64 -> unit
  (** Sleep for at least this many nanoseconds. Other OCaml threads can run. *)

  val delay_precise_ns : int64 -> unit
  (** Wait as close as possible to the requested nanoseconds. SDL can busy wait,
      and the operating system can delay the return. Other OCaml threads can
      run. No SDL context is needed. Raise [Invalid_argument] for a negative
      duration. *)

  val spin_until_ns : deadline_ns:int64 -> max_spin_ns:int64 -> bool
  (** Check an absolute deadline on the [ticks_ns] clock. Return [true] if it
      has already passed. Return [false] without waiting if more than
      [max_spin_ns] nanoseconds remain. Otherwise, poll the clock in native code
      until the deadline and return [true]. Polling uses CPU time, so use a
      short limit. The operating system can delay the return. Other OCaml
      threads can run during the wait. No SDL context is needed. Raise
      [Invalid_argument] if either argument is negative. *)
end
