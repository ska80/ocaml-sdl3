open Sdl3
open Gpu

let using release resource f =
  Fun.protect ~finally:(fun () -> release resource) (fun () -> f resource)

let ( let@ ) scope f = scope f

let byte_buffer size =
  Bigarray.Array1.create Bigarray.int8_unsigned Bigarray.c_layout size

let shader_code name =
  let dir = Filename.dirname Sys.executable_name in
  In_channel.with_open_bin
    (Filename.concat dir ("shaders/" ^ name))
    In_channel.input_all

let with_shader device stage ?(samplers = 0) ?(uniforms = 0) name =
  using release_shader
    (create_shader device ~stage ~format:Spirv ~samplers
       ~uniform_buffers:uniforms (shader_code name))

type mode = Smooth | Bloom

let mode_name = function
  | Smooth -> "Smooth"
  | Bloom -> "Bloom"

type camera = { yaw : float; pitch : float; distance : float }

let initial_camera = { yaw = 0.25; pitch = 0.13; distance = 7.4 }

type frame = { packed : bytes; uniform : byte_buffer }

let frame () = { packed = Bytes.make 96 '\000'; uniform = byte_buffer 96 }

let set_frame frame ~w ~h ~camera ~time ~pulse_age ~capacity ~seed =
  let open Rift_mesh in
  let pitch = cos camera.pitch in
  let eye =
    scale camera.distance
      (vec
         (sin camera.yaw *. pitch)
         (sin camera.pitch)
         (cos camera.yaw *. pitch))
  in
  let forward = unit (scale (-1.) eye) in
  let right = unit (cross forward (vec 0. 1. 0.)) in
  let up = cross right forward in
  let put offset x =
    Bytes.set_int32_ne frame.packed offset (Int32.bits_of_float x)
  in
  let put4 offset p w =
    put offset p.x;
    put (offset + 4) p.y;
    put (offset + 8) p.z;
    put (offset + 12) w
  in
  (* The layout matches Frame in shaders/frame.glsl. *)
  put4 0 eye time;
  put4 16 right 0.49;
  put4 32 up (float w /. float h);
  put4 48 forward 0.;
  put 64 pulse_age;
  put 68 (exp (-1.45 *. pulse_age));
  Bytes.set_int32_ne frame.packed 80 (Int32.of_int capacity);
  Bytes.set_int32_ne frame.packed 84 (Int32.of_int seed);
  for i = 0 to Bytes.length frame.packed - 1 do
    frame.uniform.{i} <- Bytes.get_uint8 frame.packed i
  done

let upload_mesh device (mesh : Rift_mesh.t) f =
  let size = String.length mesh.bytes in
  let@ dst = using release_buffer (create_vertex_buffer device ~size) in
  let data = byte_buffer size in
  for i = 0 to size - 1 do
    data.{i} <- Char.code mesh.bytes.[i]
  done;
  let upload () =
    let@ src =
      using release_upload_buffer (create_upload_buffer device ~size)
    in
    write_upload_buffer src data;
    let@ commands =
      using cancel_command_buffer (acquire_command_buffer device)
    in
    using end_copy_pass (begin_copy_pass commands) (fun pass ->
        upload_to_buffer pass ~src ~dst ~size);
    using release_fence (submit_and_acquire_fence commands) wait_fence
  in
  upload ();
  f (dst, mesh.vertices)

module Images = Compute.Images

let image_size = 256

let with_image device usage =
  let format = Rgba8_unorm in
  if not (Images.supports_format device ~format ~usage) then
    raise (Error "RGBA8 compute images are not supported by this device");
  using
    (fun image -> release_texture (Images.as_texture image))
    (Images.create device ~format ~usage ~w:image_size ~h:image_size)

type animation = {
  make_groups : Compute.pipeline;
  move_sparks : Compute.pipeline;
  args : Compute.indirect_dispatch buffer;
  group_writes : Compute.write_binding array;
  spark_reads : Compute.storage buffer array;
  spark_writes : Compute.write_binding array;
  make_field : Images.pipeline;
  paint_nebula : Images.pipeline;
  field_read : Images.readable Images.image array;
  field_write : Images.image_write array;
  nebula_write : Images.image_write array;
}

type mesh = vertex buffer * int

type t = {
  solid : mesh;
  disc : mesh;
  quad : mesh;
  sampler : sampler;
  nebula : (texture * sampler) array;
  sparks : Storage.shared buffer array;
  workload : Storage.shared buffer;
  capacity : int;
  animation : animation;
}

let with_scene device ~capacity f =
  let@ solid = upload_mesh device (Rift_mesh.metal ()) in
  let@ disc = upload_mesh device (Rift_mesh.disc ()) in
  let@ quad = upload_mesh device (Rift_mesh.quad ()) in
  let@ sampler = using release_sampler (create_sampler device ~filter:Linear) in
  let@ particles =
    using release_buffer (Storage.create_buffer device ~size:(32 * capacity))
  in
  let@ workload =
    using release_buffer (Storage.create_buffer device ~size:16)
  in
  let@ args =
    using release_buffer (Compute.create_indirect_buffer device ~size:16)
  in
  let@ make_groups =
    using Compute.release_pipeline
      (Compute.create_pipeline device ~format:Spirv ~threads:(1, 1, 1)
         ~read_write_buffers:2 ~uniform_buffers:1
         (shader_code "groups.comp.spv"))
  in
  let@ move_sparks =
    using Compute.release_pipeline
      (Compute.create_pipeline device ~format:Spirv ~threads:(64, 1, 1)
         ~read_only_buffers:1 ~read_write_buffers:1 ~uniform_buffers:1
         (shader_code "particles.comp.spv"))
  in
  let@ field = with_image device Images.Storage in
  let@ nebula = with_image device Images.Sampled_output in
  let@ make_field =
    using Images.release_pipeline
      (Images.create_pipeline device ~format:Spirv ~threads:(8, 8, 1)
         ~write_only_images:1 ~uniform_buffers:1
         (shader_code "field.comp.spv"))
  in
  let@ paint_nebula =
    using Images.release_pipeline
      (Images.create_pipeline device ~format:Spirv ~threads:(8, 8, 1)
         ~read_only_images:1 ~write_only_images:1 ~uniform_buffers:1
         (shader_code "nebula.comp.spv"))
  in
  let workload_buffer = Storage.as_compute workload in
  let animation =
    {
      make_groups;
      move_sparks;
      args;
      group_writes =
        [|
          Compute.{ buffer = Compute.indirect_as_storage args; cycle = false };
          Compute.{ buffer = workload_buffer; cycle = false };
        |];
      spark_reads = [| workload_buffer |];
      spark_writes =
        [| Compute.{ buffer = Storage.as_compute particles; cycle = false } |];
      make_field;
      paint_nebula;
      field_read = [| field |];
      field_write = [| Images.write field |];
      nebula_write = [| Images.write nebula |];
    }
  in
  f
    {
      solid;
      disc;
      quad;
      sampler;
      nebula = [| (Images.as_texture nebula, sampler) |];
      sparks = [| particles; workload |];
      workload;
      capacity;
      animation;
    }

let animate commands scene frame =
  let a = scene.animation in
  Compute.push_uniform_data commands ~slot:0 frame.uniform;
  Compute.dispatch commands a.make_groups ~reads:[||] ~writes:a.group_writes
    ~groups:(1, 1, 1);
  Compute.dispatch_indirect commands a.move_sparks ~reads:a.spark_reads
    ~writes:a.spark_writes ~args:a.args;
  let groups = ((image_size + 7) / 8, (image_size + 7) / 8, 1) in
  Images.dispatch commands a.make_field ~read_images:[||]
    ~write_images:a.field_write ~reads:[||] ~writes:[||] ~groups;
  Images.dispatch commands a.paint_nebula ~read_images:a.field_read
    ~write_images:a.nebula_write ~reads:[||] ~writes:[||] ~groups

type programs = {
  sky : graphics_pipeline;
  solid : graphics_pipeline;
  stamp : graphics_pipeline;
  portal : graphics_pipeline;
  sparks : graphics_pipeline;
}

type make_pipeline =
  ?vertex_layout:vertex_layout ->
  ?blend:Blend.t ->
  ?color_write_mask:color_component list ->
  ?depth_test:Depth.test ->
  ?depth_write:bool ->
  ?stencil:Stencil.state ->
  vertex:vertex shader ->
  fragment:fragment shader ->
  unit ->
  graphics_pipeline

let fragment_name mode name =
  name
  ^
  match mode with
  | Smooth -> ".frag.spv"
  | Bloom -> "_bloom.frag.spv"

let with_programs device mode (create : make_pipeline) f =
  let@ screen = with_shader device Vertex "screen.vert.spv" in
  let@ sky_shader =
    with_shader device Fragment ~uniforms:1 (fragment_name mode "sky")
  in
  let@ sky =
    using release_graphics_pipeline
      (create ~vertex:screen ~fragment:sky_shader ())
  in
  let@ vertex = with_shader device Vertex ~uniforms:1 "metal.vert.spv" in
  let@ fragment =
    with_shader device Fragment ~uniforms:1 (fragment_name mode "metal")
  in
  let@ solid =
    using release_graphics_pipeline
      (create ~vertex_layout:Rift_mesh.metal_layout ~depth_test:Less ~vertex
         ~fragment ())
  in
  let@ aperture = with_shader device Vertex ~uniforms:1 "aperture.vert.spv" in
  let@ mask = with_shader device Fragment "mask.frag.spv" in
  let mark = Stencil.state (Stencil.face ~pass:Replace Always) in
  let equal = Stencil.state ~write_mask:0 (Stencil.face Equal) in
  let@ stamp =
    using release_graphics_pipeline
      (create ~vertex_layout:Rift_mesh.aperture_layout ~color_write_mask:[]
         ~depth_test:Less ~depth_write:false ~stencil:mark ~vertex:aperture
         ~fragment:mask ())
  in
  let@ portal_shader =
    with_shader device Fragment ~samplers:1 (fragment_name mode "portal")
  in
  let@ portal =
    using release_graphics_pipeline
      (create ~vertex_layout:Rift_mesh.aperture_layout ~depth_test:Less
         ~depth_write:false ~stencil:equal ~vertex:aperture
         ~fragment:portal_shader ())
  in
  let@ spark_vertex =
    using release_shader
      (Storage.create_shader device ~stage:Vertex ~format:Spirv
         ~uniform_buffers:1 ~storage_buffers:2
         (shader_code "sparks.vert.spv"))
  in
  let@ spark_fragment =
    with_shader device Fragment (fragment_name mode "sparks")
  in
  let@ sparks =
    using release_graphics_pipeline
      (create ~blend:Blend.additive ~depth_test:Less ~depth_write:false
         ~stencil:equal ~vertex:spark_vertex ~fragment:spark_fragment ())
  in
  f { sky; solid; stamp; portal; sparks }

let sample_count device stencil_format format =
  List.find_opt
    (fun (samples, _) ->
      Multisample.supports_color_format device ~format ~samples
      && Stencil.Multisample.supports_format device ~format:stencil_format
           ~samples)
    Multisample.[ (Four, 4); (Two, 2); (Eight, 8) ]

let stencil_format device =
  match
    List.find_opt
      (Stencil.supports_format device)
      Stencil.[ D24_unorm_s8_uint; D32_float_s8_uint ]
  with
  | Some format -> format
  | None -> raise (Error "This example needs a depth and stencil target")

type layer = {
  programs : programs;
  begin_pass : command_buffer -> render_pass;
  bindings : (texture * sampler) array;
  samples : int;
}

type layers = { smooth : layer; bloom : layer }

let clear = Color.rgb 3 5 10

let format = Rgba8_unorm

let with_smooth device scene ~w ~h stencil_format f =
  let@ color =
    using release_texture
      (create_texture device ~format ~usage:Sampled_color_target ~w ~h)
  in
  let bindings = [| (color, scene.sampler) |] in
  match sample_count device stencil_format format with
  | Some (samples, count) ->
      let@ target =
        using Stencil.Multisample.release_target
          (Stencil.Multisample.create_target device ~format ~stencil_format
             ~samples ~w ~h)
      in
      let create ?vertex_layout ?blend ?color_write_mask ?depth_test
          ?depth_write ?stencil ~vertex ~fragment () =
        Stencil.Multisample.create_graphics_pipeline ?vertex_layout ?blend
          ?color_write_mask ?depth_test ?depth_write ?stencil target ~vertex
          ~fragment ~primitive:Triangle_list
      in
      let@ programs = with_programs device Smooth create in
      let begin_pass commands =
        Stencil.Multisample.begin_render_pass commands ~target ~resolve:color
          ~clear
      in
      f { programs; begin_pass; bindings; samples = count }
  | None ->
      let@ target =
        using Stencil.release_target
          (Stencil.create_target device ~format:stencil_format ~w ~h)
      in
      let create ?vertex_layout ?blend ?color_write_mask ?depth_test
          ?depth_write ?stencil ~vertex ~fragment () =
        Stencil.create_graphics_pipeline ?vertex_layout ?blend ?color_write_mask
          ?depth_test ?depth_write ?stencil device ~format ~stencil_format
          ~vertex ~fragment ~primitive:Triangle_list
      in
      let@ programs = with_programs device Smooth create in
      let begin_pass commands =
        Stencil.begin_render_pass commands ~target:color ~load:(Clear clear)
          ~stencil:target
      in
      f { programs; begin_pass; bindings; samples = 1 }

let with_bloom device scene ~w ~h stencil_format f =
  let with_color f =
    using release_texture
      (create_texture device ~format ~usage:Sampled_color_target ~w ~h)
      f
  in
  let@ color = with_color in
  let@ emission = with_color in
  let@ stencil_target =
    using Stencil.release_target
      (Stencil.create_target device ~format:stencil_format ~w ~h)
  in
  let create ?vertex_layout ?blend ?color_write_mask ?depth_test ?depth_write
      ?stencil ~vertex ~fragment () =
    let depth =
      Color_targets.stencil_state ?depth_test ?depth_write ?stencil
        stencil_format
    in
    let emission_mask =
      Option.value color_write_mask ~default:[ Red; Green; Blue ]
    in
    let outputs =
      Color_targets.
        [
          output ?blend ?color_write_mask format;
          output ?blend ~color_write_mask:emission_mask format;
        ]
    in
    Color_targets.create_graphics_pipeline ?vertex_layout ~depth device ~outputs
      ~vertex ~fragment ~primitive:Triangle_list
  in
  let@ programs = with_programs device Bloom create in
  let targets =
    Color_targets.
      [
        target color ~load:(Clear clear);
        target emission ~load:(Clear (Color.rgb 0 0 0));
      ]
  in
  let depth = Color_targets.stencil_target stencil_target in
  let begin_pass commands =
    Color_targets.begin_render_pass ~depth commands ~targets
  in
  f
    {
      programs;
      begin_pass;
      bindings = [| (color, scene.sampler); (emission, scene.sampler) |];
      samples = 1;
    }

let with_layers device scene ~w ~h f =
  let z = stencil_format device in
  let@ smooth = with_smooth device scene ~w ~h z in
  let@ bloom = with_bloom device scene ~w ~h z in
  f { smooth; bloom }

let layer layers = function
  | Smooth -> layers.smooth
  | Bloom -> layers.bloom

let draw_mesh pass pipeline (buffer, vertices) =
  bind_graphics_pipeline pass pipeline;
  bind_vertex_buffer pass buffer;
  draw_primitives pass ~vertices

let record commands scene layer frame =
  animate commands scene frame;
  push_uniform_data commands ~stage:Vertex ~slot:0 frame.uniform;
  push_uniform_data commands ~stage:Fragment ~slot:0 frame.uniform;
  let programs = layer.programs in
  using end_render_pass (layer.begin_pass commands) (fun pass ->
      bind_graphics_pipeline pass programs.sky;
      draw_primitives pass ~vertices:3;
      draw_mesh pass programs.solid scene.solid;
      Stencil.set_reference pass 1;
      draw_mesh pass programs.stamp scene.disc;
      let buffer, vertices = scene.quad in
      bind_graphics_pipeline pass programs.portal;
      bind_vertex_buffer pass buffer;
      bind_samplers pass ~stage:Fragment scene.nebula;
      draw_primitives pass ~vertices;
      bind_graphics_pipeline pass programs.sparks;
      Storage.bind_buffers pass ~stage:Vertex scene.sparks;
      draw_primitives pass ~vertices:6 ~instances:scene.capacity)

type screen = {
  smooth_screen : graphics_pipeline;
  bloom_screen : graphics_pipeline;
}

let with_screen device create f =
  let@ vertex = with_shader device Vertex "screen.vert.spv" in
  let@ smooth = with_shader device Fragment ~samplers:1 "present.frag.spv" in
  let@ bloom =
    with_shader device Fragment ~samplers:2 "present_bloom.frag.spv"
  in
  let@ smooth_screen =
    using release_graphics_pipeline (create ~vertex ~fragment:smooth)
  in
  let@ bloom_screen =
    using release_graphics_pipeline (create ~vertex ~fragment:bloom)
  in
  f { smooth_screen; bloom_screen }

let present pass screen mode layer =
  bind_graphics_pipeline pass
    (match mode with
    | Smooth -> screen.smooth_screen
    | Bloom -> screen.bloom_screen);
  bind_samplers pass ~stage:Fragment layer.bindings;
  draw_primitives pass ~vertices:3
