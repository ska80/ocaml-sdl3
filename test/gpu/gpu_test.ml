open Sdl3

let check condition message = if not condition then failwith message

let invalid f =
  match f () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "Expected Invalid_argument"

let using destroy handle f =
  Fun.protect ~finally:(fun () -> destroy handle) (fun () -> f handle)

let ( let@ ) scope f = scope f
let rect x y w h = Rect.make ~x ~y ~w ~h

let byte_buffer size =
  Bigarray.Array1.create Bigarray.int8_unsigned Bigarray.c_layout size

let packed_bytes bytes =
  Bigarray.Array1.init Bigarray.int8_unsigned Bigarray.c_layout
    (Bytes.length bytes) (Bytes.get_uint8 bytes)

let with_copy_pass commands f =
  using Gpu.end_copy_pass (Gpu.begin_copy_pass commands) f

let with_color_pass ?mip_level ?store ?cycle commands ~target ~load f =
  using Gpu.end_render_pass
    (Gpu.begin_render_pass ?mip_level ?store ?cycle commands ~target ~load)
    f

let submit_gpu device record =
  let open Gpu in
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      record commands;
      using release_fence (submit_and_acquire_fence commands) wait_fence)

let bytes_match ?(tolerance = 0) actual expected =
  let size = String.length expected in
  let rec matches i =
    i = size
    ||
    let got = actual.{i} and want = Char.code expected.[i] in
    if abs (got - want) <= tolerance then matches (i + 1)
    else (
      Printf.eprintf "GPU byte %d: got %d, expected %d\n%!" i got want;
      false)
  in
  Bigarray.Array1.dim actual = size && matches 0

let gpu_buffer_matches device src expected =
  let open Gpu in
  let size = String.length expected in
  let@ dst =
    using release_download_buffer (create_download_buffer device ~size)
  in
  submit_gpu device (fun commands ->
      with_copy_pass commands (fun pass ->
          download_from_buffer pass ~src ~dst ~size));
  let actual = byte_buffer size in
  read_download_buffer dst actual;
  bytes_match actual expected

let gpu_texture_data device src ~size =
  let open Gpu in
  let@ dst =
    using release_download_buffer
      (create_download_buffer device ~size:((size + 3) land lnot 3))
  in
  submit_gpu device (fun commands ->
      with_copy_pass commands (fun pass -> download_from_texture pass ~src ~dst));
  let actual = byte_buffer size in
  read_download_buffer dst actual;
  actual

let gpu_texture_matches device src expected ~tolerance =
  let actual = gpu_texture_data device src ~size:(String.length expected) in
  bytes_match ~tolerance actual expected

let create_color_target device claim =
  Gpu.(
    create_texture device ~format:(swapchain_format claim) ~usage:Color_target
      ~w:1 ~h:1)

let image_bytes ?(bgra = false) ~w ~h pixel =
  let expected = Bytes.create (w * h * 4) in
  for y = 0 to h - 1 do
    for x = 0 to w - 1 do
      let { Color.r; g; b; a } = pixel x y in
      let offset = 4 * ((y * w) + x) in
      Bytes.set_uint8 expected offset (if bgra then b else r);
      Bytes.set_uint8 expected (offset + 1) g;
      Bytes.set_uint8 expected (offset + 2) (if bgra then r else b);
      Bytes.set_uint8 expected (offset + 3) a
    done
  done;
  expected

let image_matches device ?(tolerance = 0) ?mip_level target pixel =
  let region = Gpu.texture_region ?mip_level target in
  let { Rect.w; h; _ } = region.rect in
  let bgra =
    match Gpu.texture_format target with
    | Bgra8_unorm | Bgra8_srgb -> true
    | Rgba8_unorm | Rgba8_srgb -> false
    | _ -> failwith "Expected an 8-bit RGBA or BGRA target"
  in
  let expected = image_bytes ~bgra ~w ~h pixel in
  gpu_texture_matches device region (Bytes.to_string expected) ~tolerance

let color_target_matches device target color ~tolerance =
  image_matches device ~tolerance target (fun _ _ -> color)

let command_buffers device =
  let open Gpu in
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      using cancel_command_buffer (acquire_command_buffer device) (fun other ->
          invalid (fun () -> destroy_device device);
          Domain.join
            (Domain.spawn (fun () ->
                 invalid (fun () -> submit_command_buffer commands);
                 invalid (fun () -> cancel_command_buffer commands)));
          cancel_command_buffer commands;
          invalid (fun () -> submit_command_buffer commands);
          submit_command_buffer other;
          invalid (fun () -> submit_command_buffer other)));
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      using release_fence (submit_and_acquire_fence commands) (fun fence ->
          invalid (fun () -> destroy_device device);
          invalid (fun () -> submit_and_acquire_fence commands);
          Domain.join
            (Domain.spawn (fun () -> invalid (fun () -> release_fence fence)));
          wait_fence fence;
          check (fence_signaled fence) "Fence after wait";
          release_fence fence;
          invalid (fun () -> fence_signaled fence)))

let buffer_uploads device =
  let open Gpu in
  let old_data = packed_bytes (Bytes.of_string "0123456789abcdef") in
  let new_data = packed_bytes (Bytes.of_string "wxyz") in
  invalid (fun () -> create_vertex_buffer device ~size:0);
  invalid (fun () -> create_index_buffer device ~format:Uint16 ~size:6);
  invalid (fun () -> create_upload_buffer device ~size:(-4));
  (if Sys.int_size > 32 then
     let overflow = Int64.to_int 4_294_967_296L in
     invalid (fun () -> create_vertex_buffer device ~size:overflow));
  using release_buffer (create_vertex_buffer device ~size:16) (fun dst ->
      invalid (fun () -> destroy_device device);
      using release_upload_buffer (create_upload_buffer device ~size:16)
        (fun src ->
          using cancel_command_buffer (acquire_command_buffer device)
            (fun commands ->
              let closed_pass =
                with_copy_pass commands (fun pass ->
                    invalid (fun () -> begin_copy_pass commands);
                    invalid (fun () -> submit_command_buffer commands);
                    invalid (fun () -> submit_and_acquire_fence commands);
                    invalid (fun () -> cancel_command_buffer commands);
                    Domain.join
                      (Domain.spawn (fun () ->
                           invalid (fun () -> end_copy_pass pass);
                           invalid (fun () -> write_upload_buffer src old_data);
                           invalid (fun () -> release_buffer dst)));
                    invalid (fun () -> upload_to_buffer pass ~src ~dst ~size:4);
                    invalid (fun () ->
                        write_upload_buffer src (packed_bytes Bytes.empty));
                    invalid (fun () ->
                        write_upload_buffer src (packed_bytes (Bytes.create 20)));
                    write_upload_buffer src old_data;
                    invalid (fun () ->
                        upload_to_buffer ~src_offset:2 pass ~src ~dst ~size:4);
                    invalid (fun () ->
                        upload_to_buffer ~dst_offset:16 pass ~src ~dst ~size:4);
                    invalid (fun () ->
                        upload_to_buffer ~cycle:true pass ~src ~dst ~size:4);
                    upload_to_buffer ~src_offset:4 pass ~src ~dst ~size:12;
                    write_upload_buffer src new_data;
                    invalid (fun () ->
                        upload_to_buffer ~src_offset:4 pass ~src ~dst ~size:4);
                    upload_to_buffer ~dst_offset:12 pass ~src ~dst ~size:4;
                    pass)
              in
              invalid (fun () -> upload_to_buffer closed_pass ~src ~dst ~size:4);
              release_upload_buffer src;
              invalid (fun () -> write_upload_buffer src old_data);
              using release_fence (submit_and_acquire_fence commands) wait_fence;
              invalid (fun () -> begin_copy_pass commands)));
      check
        (gpu_buffer_matches device dst "456789abcdefwxyz")
        "GPU upload bytes";
      using release_upload_buffer (create_upload_buffer device ~size:4)
        (fun src ->
          write_upload_buffer src new_data;
          using cancel_command_buffer (acquire_command_buffer device)
            (fun commands ->
              with_copy_pass commands (fun pass ->
                  upload_to_buffer pass ~src ~dst ~size:4);
              cancel_command_buffer commands));
      check
        (gpu_buffer_matches device dst "456789abcdefwxyz")
        "Canceled upload changed bytes");
  using release_upload_buffer (create_upload_buffer device ~size:4) (fun _ ->
      invalid (fun () -> destroy_device device))

let buffer_downloads device =
  let open Gpu in
  let make size = create_download_buffer device ~size in
  invalid (fun () -> make 0);
  invalid (fun () -> make 7);
  if Sys.int_size > 32 then
    invalid (fun () -> make (Int64.to_int 4_294_967_296L));
  let@ dst = using release_download_buffer (make 16) in
  invalid (fun () -> destroy_device device);
  let@ second = using release_download_buffer (make 4) in
  let@ src =
    using release_buffer (create_index_buffer device ~format:Uint16 ~size:16)
  in
  let data = packed_bytes (Bytes.make 14 '!') in
  let read () = read_download_buffer ~dst_offset:3 dst data in
  invalid read;
  wait_idle device;
  invalid read;
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  let pass =
    with_copy_pass commands (fun pass ->
        let@ upload =
          using release_upload_buffer (create_upload_buffer device ~size:16)
        in
        write_upload_buffer upload
          (packed_bytes (Bytes.of_string "0123456789abcdef"));
        upload_to_buffer pass ~src:upload ~dst:src ~size:16;
        invalid (fun () ->
            download_from_buffer ~src_offset:2 pass ~src ~dst ~size:4);
        invalid (fun () ->
            download_from_buffer ~dst_offset:2 pass ~src ~dst ~size:4);
        invalid (fun () ->
            download_from_buffer ~src_offset:16 pass ~src ~dst ~size:4);
        invalid (fun () ->
            download_from_buffer ~dst_offset:12 pass ~src ~dst ~size:8);
        invalid (fun () -> download_from_buffer pass ~src ~dst ~size:0);
        invalid (fun () -> download_from_buffer pass ~src ~dst ~size:2);
        download_from_buffer ~src_offset:4 ~dst_offset:8 pass ~src ~dst ~size:8;
        invalid (fun () -> download_from_buffer pass ~src ~dst ~size:4);
        download_from_buffer ~src_offset:12 pass ~src ~dst:second ~size:4;
        invalid read;
        pass)
  in
  invalid (fun () -> download_from_buffer pass ~src ~dst:second ~size:4);
  wait_idle device;
  invalid read;
  let@ fence = using release_fence (submit_and_acquire_fence commands) in
  let@ next = using cancel_command_buffer (acquire_command_buffer device) in
  with_copy_pass next (fun pass ->
      invalid (fun () -> download_from_buffer pass ~src ~dst ~size:4));
  (* Another fence's wait and a query do not make this batch ready. *)
  submit_gpu device ignore;
  ignore (fence_signaled fence);
  invalid read;
  Gc.compact ();
  wait_fence fence;
  check (fence_signaled fence) "Download fence after wait";
  let data2 = byte_buffer 4 in
  read_download_buffer second data2;
  check (bytes_match data2 "cdef") "Two downloads in one submission";
  release_download_buffer second;
  invalid (fun () -> read_download_buffer dst (byte_buffer 7));
  invalid (fun () -> read_download_buffer ~dst_offset:(-1) dst data);
  invalid (fun () -> read_download_buffer ~dst_offset:max_int dst data);
  invalid (fun () -> read_download_buffer ~pitch:7 dst data);
  Domain.join
    (Domain.spawn (fun () ->
         invalid read;
         invalid (fun () -> release_download_buffer dst)));
  read ();
  check (bytes_match data "!!!456789ab!!!") "Buffer download with offsets";
  let@ canceled = using cancel_command_buffer (acquire_command_buffer device) in
  with_copy_pass canceled (fun pass ->
      download_from_buffer pass ~src ~dst ~size:4);
  wait_fence fence;
  invalid read;
  cancel_command_buffer canceled;
  invalid read;
  release_fence fence;
  with_copy_pass next (fun pass ->
      invalid (fun () -> download_from_buffer pass ~src ~dst:second ~size:4);
      Domain.join
        (Domain.spawn (fun () ->
             invalid (fun () -> download_from_buffer pass ~src ~dst ~size:4)));
      download_from_buffer ~src_offset:8 pass ~src ~dst ~size:4);
  release_buffer src;
  submit_command_buffer next;
  invalid read;
  wait_idle device;
  read_download_buffer dst data2;
  check (bytes_match data2 "89ab") "Download after cancel and wait_idle";
  release_download_buffer dst;
  invalid read;
  check (bytes_match data2 "89ab") "Bigarray outlives the download buffer"

let sampled_handles device =
  let open Gpu in
  invalid (fun () -> create_sampled_texture device ~w:0 ~h:2);
  invalid (fun () -> create_sampled_texture device ~w:2 ~h:16385);
  using release_texture (create_sampled_texture device ~w:2 ~h:2)
    (fun texture ->
      invalid (fun () -> destroy_device device);
      Domain.join
        (Domain.spawn (fun () -> invalid (fun () -> release_texture texture))));
  using release_sampler (create_sampler device ~filter:Nearest) (fun sampler ->
      invalid (fun () -> destroy_device device);
      Domain.join
        (Domain.spawn (fun () -> invalid (fun () -> release_sampler sampler))))

let frames claim =
  check (Gpu.supports_present_mode claim Vsync) "Vsync support";
  check (Gpu.supports_composition claim Sdr) "SDR support";
  let mode =
    if Gpu.supports_present_mode claim Immediate then Gpu.Immediate
    else Gpu.Vsync
  in
  Gpu.set_swapchain_parameters claim ~composition:Sdr ~present_mode:mode;
  for i = 0 to 3 do
    let color = Color.rgb (i * 32) 96 192 in
    check (Gpu.clear_and_present claim color) "No frame submitted"
  done

let with_render_pass ?(record = fun _ -> ()) device claim ~clear f =
  let open Gpu in
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      record commands;
      match begin_swapchain_render_pass commands claim ~clear with
      | None -> failwith "No swapchain render pass"
      | Some pass ->
          Fun.protect
            ~finally:(fun () ->
              end_render_pass pass;
              using release_fence (submit_and_acquire_fence commands) wait_fence)
            (fun () -> f commands pass))

let render_pass device claim =
  let open Gpu in
  let clear = Color.rgb 40 80 120 in
  using cancel_command_buffer (acquire_command_buffer device) (fun spare ->
      let commands =
        with_render_pass device claim ~clear (fun commands pass ->
            Gc.full_major ();
            let w, h = render_pass_size pass in
            check (w > 0 && h > 0) "Acquired swapchain image size";
            set_viewport pass None;
            set_scissor pass None;
            invalid (fun () -> submit_command_buffer commands);
            invalid (fun () -> submit_and_acquire_fence commands);
            invalid (fun () -> begin_copy_pass commands);
            invalid (fun () ->
                begin_swapchain_render_pass commands claim ~clear);
            invalid (fun () -> begin_swapchain_render_pass spare claim ~clear);
            invalid (fun () -> clear_and_present claim clear);
            invalid (fun () ->
                set_swapchain_parameters claim ~composition:Sdr
                  ~present_mode:Vsync);
            end_render_pass pass;
            invalid (fun () -> cancel_command_buffer commands);
            invalid (fun () -> release_window claim);
            commands)
      in
      invalid (fun () -> begin_swapchain_render_pass commands claim ~clear);
      check (clear_and_present claim clear) "Claim reusable after submission")

let wrong_transfer_device device other =
  let open Gpu in
  let data = packed_bytes (Bytes.of_string "data") in
  let with_resources d f =
    let@ src = using release_upload_buffer (create_upload_buffer d ~size:4) in
    write_upload_buffer src data;
    let@ dst = using release_buffer (create_vertex_buffer d ~size:4) in
    let@ texture =
      using release_texture
        (create_texture d ~format:Rgba8_unorm ~usage:Sampled_color_target ~w:1
           ~h:1)
    in
    let@ download =
      using release_download_buffer (create_download_buffer d ~size:4)
    in
    f (src, dst, texture, download)
  in
  let@ src, dst, texture, download = with_resources device in
  let@ other_src, other_dst, other_texture, other_download =
    with_resources other
  in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  let here = texture_region texture and there = texture_region other_texture in
  let@ foreign_atlas =
    using release_texture
      (create_texture ~mip_levels:2 other ~format:Rgba8_unorm
         ~usage:Sampled_color_target ~w:2 ~h:2)
  in
  invalid (fun () -> generate_mipmaps commands foreign_atlas);
  invalid (fun () ->
      begin_render_pass commands ~target:other_texture ~load:Dont_care);
  invalid (fun () -> blit_texture commands ~src:there ~dst:here ~load:Dont_care);
  invalid (fun () -> blit_texture commands ~src:here ~dst:there ~load:Dont_care);
  with_copy_pass commands (fun pass ->
      invalid (fun () -> copy_texture pass ~src:there ~dst:here);
      invalid (fun () -> copy_texture pass ~src:here ~dst:there);
      invalid (fun () -> upload_to_buffer pass ~src:other_src ~dst ~size:4);
      invalid (fun () -> upload_to_buffer pass ~src ~dst:other_dst ~size:4);
      invalid (fun () ->
          upload_to_texture ~rect:here.rect pass ~src:other_src ~dst:texture);
      invalid (fun () ->
          upload_to_texture ~rect:there.rect pass ~src ~dst:other_texture);
      invalid (fun () ->
          download_from_buffer pass ~src:other_dst ~dst:download ~size:4);
      invalid (fun () ->
          download_from_buffer pass ~src:dst ~dst:other_download ~size:4);
      invalid (fun () -> download_from_texture pass ~src:there ~dst:download);
      invalid (fun () ->
          download_from_texture pass ~src:here ~dst:other_download))

let wrong_device device context claim =
  let open Gpu in
  using destroy_device
    (create_device ~driver:(driver device) context (shader_formats device))
    (fun other ->
      wrong_transfer_device device other;
      using cancel_command_buffer (acquire_command_buffer other)
        (fun commands ->
          invalid (fun () ->
              begin_swapchain_render_pass commands claim
                ~clear:(Color.rgb 0 0 0))))

let shader_code file =
  In_channel.with_open_bin (Filename.concat "shaders" file) In_channel.input_all

let compute_buffers device context =
  let open Gpu in
  let code = shader_code "storage.comp.spv" in
  let make ?(read_only_buffers = 1) ?(read_write_buffers = 1)
      ?(uniform_buffers = 1) ?(threads = (4, 1, 1)) () =
    Compute.create_pipeline device ~format:Spirv ~read_only_buffers
      ~read_write_buffers ~uniform_buffers ~threads code
  in
  invalid (fun () -> Compute.create_buffer device ~size:2);
  invalid (fun () -> Compute.create_indirect_buffer device ~size:8);
  invalid (fun () -> make ~read_only_buffers:9 ());
  invalid (fun () -> make ~read_write_buffers:(-1) ());
  invalid (fun () -> make ~uniform_buffers:5 ());
  invalid (fun () -> make ~threads:(0, 1, 1) ());
  invalid (fun () -> make ~threads:(128, 2, 1) ());
  invalid (fun () -> make ~threads:(1, 1, 65) ());
  let@ pipeline = using Compute.release_pipeline (make ()) in
  let vectors = 6 in
  let words = 4 * vectors in
  let size = 4 * words in
  let bytes n f =
    let b = Bytes.create (4 * n) in
    for i = 0 to n - 1 do
      Bytes.set_int32_ne b (4 * i) (Int32.of_int (f i))
    done;
    b
  in
  let initial i = (i * 7) + 1 in
  let first i = (3 * initial i) + 5 in
  let second i = (3 * first i) + 2 in
  let with_storage f =
    using release_buffer (Compute.create_buffer device ~size) f
  in
  let@ input = with_storage in
  let@ middle = with_storage in
  let@ output = with_storage in
  let@ args =
    using release_buffer (Compute.create_indirect_buffer device ~size:32)
  in
  let args_storage = Compute.indirect_as_storage args in
  let@ args_input =
    using release_buffer (Compute.create_buffer device ~size:32)
  in
  let@ args_upload =
    using release_upload_buffer (create_upload_buffer device ~size:32)
  in
  (* The second padded record becomes (4,1,1), while the first becomes (1,1,1). *)
  write_upload_buffer args_upload
    (packed_bytes (bytes 8 (fun i -> if i = 4 then 1 else 0)));
  let vertex_size = size + 16 in
  let@ vertex =
    using release_buffer (create_vertex_buffer device ~size:vertex_size)
  in
  let@ upload =
    using release_upload_buffer (create_upload_buffer device ~size)
  in
  let@ vertex_upload =
    using release_upload_buffer (create_upload_buffer device ~size:vertex_size)
  in
  let@ target =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:1 ~h:1)
  in
  let untouched = Bytes.make vertex_size '\165' in
  write_upload_buffer upload (packed_bytes (bytes words initial));
  write_upload_buffer vertex_upload (packed_bytes untouched);
  let parameters ?(count = vectors) add =
    packed_bytes
      (bytes 4 (function
        | 0 -> add
        | 1 -> count
        | _ -> 0))
  in
  let reads = [| input |] in
  let writes = [| Compute.{ buffer = middle; cycle = true } |] in
  let groups = (2, 1, 1) in
  let dispatch commands =
    Compute.dispatch commands pipeline ~reads ~writes ~groups
  in
  let@ other =
    using destroy_device
      (create_device ~driver:(driver device) context (shader_formats device))
  in
  let@ foreign = using release_buffer (Compute.create_buffer other ~size) in
  submit_gpu device (fun commands ->
      invalid (fun () -> destroy_device device);
      with_copy_pass commands (fun pass ->
          invalid (fun () -> dispatch commands);
          invalid (fun () ->
              Compute.push_uniform_data commands ~slot:0 (parameters 5));
          upload_to_buffer pass ~src:upload ~dst:input ~size;
          upload_to_buffer pass ~src:upload ~dst:output ~size;
          upload_to_buffer pass ~src:args_upload ~dst:args_input ~size:32;
          upload_to_buffer pass ~src:vertex_upload ~dst:vertex ~size:vertex_size);
      push_uniform_data commands ~stage:Vertex ~slot:0 (parameters 5);
      invalid (fun () -> dispatch commands);
      invalid (fun () ->
          Compute.push_uniform_data commands ~slot:4 (parameters 5));
      Compute.push_uniform_data commands ~slot:0 (parameters 5);
      using cancel_command_buffer (acquire_command_buffer device) (fun spare ->
          with_color_pass spare ~target ~load:Dont_care (fun _ ->
              invalid (fun () -> dispatch commands)));
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads:[||] ~writes ~groups);
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads ~writes:[||] ~groups);
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads ~writes ~groups:(0, 1, 1));
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads ~writes ~groups:(1, 65536, 1));
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads:[| foreign |] ~writes
            ~groups);
      invalid (fun () ->
          Compute.dispatch commands pipeline ~reads:[| middle |] ~writes ~groups);
      dispatch commands;
      Compute.push_uniform_data commands ~slot:0 (parameters ~count:2 1);
      Compute.dispatch commands pipeline ~reads:[| args_input |]
        ~writes:[| Compute.{ buffer = args_storage; cycle = false } |]
        ~groups:(1, 1, 1);
      Compute.push_uniform_data commands ~slot:0 (parameters 2);
      let reads = [| middle |]
      and writes = [| Compute.{ buffer = output; cycle = false } |] in
      List.iter
        (fun offset ->
          invalid (fun () ->
              Compute.dispatch_indirect ~offset commands pipeline ~reads ~writes
                ~args))
        [ -4; 2; 24 ];
      invalid (fun () ->
          Compute.dispatch_indirect ~offset:16 commands pipeline
            ~reads:[| args_storage |] ~writes ~args);
      invalid (fun () ->
          Compute.dispatch_indirect ~offset:16 commands pipeline ~reads
            ~writes:[| Compute.{ buffer = args_storage; cycle = true } |]
            ~args);
      Compute.dispatch_indirect ~offset:16 commands pipeline ~reads ~writes
        ~args;
      release_buffer args_storage;
      invalid (fun () ->
          Compute.dispatch_indirect ~offset:16 commands pipeline ~reads ~writes
            ~args);
      with_copy_pass commands (fun pass ->
          invalid (fun () -> copy_buffer pass ~src:output ~dst:output ~size);
          invalid (fun () ->
              copy_buffer ~src_offset:2 pass ~src:output ~dst:vertex ~size:4);
          invalid (fun () ->
              copy_buffer ~src_offset:16 pass ~src:output ~dst:vertex ~size);
          invalid (fun () ->
              copy_buffer ~dst_offset:vertex_size pass ~src:output ~dst:vertex
                ~size:4);
          invalid (fun () -> copy_buffer pass ~src:foreign ~dst:vertex ~size:4);
          copy_buffer ~src_offset:16 ~dst_offset:16 pass ~src:output ~dst:vertex
            ~size:(size - 16));
      Compute.release_pipeline pipeline;
      invalid (fun () -> dispatch commands));
  check
    (gpu_buffer_matches device middle (Bytes.to_string (bytes words first)))
    "First compute dispatch writes the complete storage buffer";
  let result = bytes words second in
  check
    (gpu_buffer_matches device output (Bytes.to_string result))
    "Indirect dispatch reads GPU-generated counts at the requested offset";
  Bytes.blit result 16 untouched 16 (size - 16);
  check
    (gpu_buffer_matches device vertex (Bytes.to_string untouched))
    "A GPU copy to a vertex buffer preserves the surrounding bytes"

let graphics_storage device context =
  let open Gpu in
  let words a b c d =
    let bytes = Bytes.create 16 in
    List.iteri
      (fun i n -> Bytes.set_int32_ne bytes (4 * i) (Int32.of_int n))
      [ a; b; c; d ];
    packed_bytes bytes
  in
  let@ source = using release_buffer (Compute.create_buffer device ~size:16) in
  let@ shared = using release_buffer (Storage.create_buffer device ~size:16) in
  let compute_view = Storage.as_compute shared in
  let@ fragment_data =
    using release_buffer (Storage.create_buffer device ~size:16)
  in
  let@ stale = using release_buffer (Storage.create_buffer device ~size:16) in
  let with_upload data size f =
    using release_upload_buffer (create_upload_buffer device ~size)
      (fun upload ->
        write_upload_buffer upload data;
        f upload)
  in
  let@ source_upload = with_upload (words 20 0 30 0) 16 in
  let@ frag_upload = with_upload (words 0 103 0 0) 16 in
  let@ tint_upload = with_upload (packed_bytes (Bytes.make 4 '\255')) 4 in
  let index_bytes = Bytes.create 8 in
  List.iteri
    (fun i n -> Bytes.set_uint16_ne index_bytes (2 * i) n)
    [ 0; 1; 2; 0 ];
  let@ index_upload = with_upload (packed_bytes index_bytes) 8 in
  let@ indices =
    using release_buffer (create_index_buffer device ~format:Uint16 ~size:8)
  in
  let@ texture =
    using release_texture (create_sampled_texture device ~w:1 ~h:1)
  in
  let@ sampler =
    using release_sampler (create_sampler device ~filter:Nearest)
  in
  let@ compute =
    using Compute.release_pipeline
      (Compute.create_pipeline device ~format:Spirv ~threads:(4, 1, 1)
         ~read_only_buffers:1 ~read_write_buffers:1 ~uniform_buffers:1
         (shader_code "storage.comp.spv"))
  in
  let vertex_code = shader_code "storage.vert.spv" in
  invalid (fun () ->
      Storage.create_shader device ~stage:Vertex ~format:Spirv
        ~storage_buffers:9 vertex_code);
  let@ vertex =
    using release_shader
      (Storage.create_shader device ~stage:Vertex ~format:Spirv
         ~storage_buffers:1 vertex_code)
  in
  let@ fragment =
    using release_shader
      (Storage.create_shader device ~stage:Fragment ~format:Spirv ~samplers:1
         ~storage_buffers:1
         (shader_code "storage.frag.spv"))
  in
  using Renderer.destroy (Renderer.create_gpu_offscreen ~device context)
    (fun renderer ->
      invalid (fun () ->
          Renderer.create_gpu_render_state renderer ~draw:Textured ~fragment));
  let format = Rgba8_unorm in
  let with_target f =
    using release_texture
      (create_texture device ~format ~usage:Color_target ~w:2 ~h:2)
      f
  in
  let@ target = with_target in
  let@ indexed = with_target in
  let@ pipeline =
    using release_graphics_pipeline
      (create_graphics_pipeline device ~format ~vertex ~fragment
         ~primitive:Triangle_list)
  in
  let@ other =
    using destroy_device
      (create_device ~driver:(driver device) context (shader_formats device))
  in
  let@ foreign = using release_buffer (Storage.create_buffer other ~size:16) in
  let clear = Color.rgb 0 0 0 in
  let bind pass =
    bind_graphics_pipeline pass pipeline;
    bind_samplers pass ~stage:Fragment [| (texture, sampler) |];
    Storage.bind_buffers pass ~stage:Vertex [| shared |];
    Storage.bind_buffers pass ~stage:Fragment [| fragment_data |]
  in
  submit_gpu device (fun commands ->
      with_copy_pass commands (fun pass ->
          upload_to_buffer pass ~src:source_upload ~dst:source ~size:16;
          upload_to_buffer pass ~src:frag_upload ~dst:fragment_data ~size:16;
          upload_to_buffer pass ~src:index_upload ~dst:indices ~size:8;
          upload_to_texture pass ~src:tint_upload ~dst:texture);
      Compute.push_uniform_data commands ~slot:0 (words 1 1 0 0);
      Compute.dispatch commands compute ~reads:[| source |]
        ~writes:[| Compute.{ buffer = compute_view; cycle = false } |]
        ~groups:(1, 1, 1);
      with_color_pass commands ~target ~load:(Clear clear) (fun pass ->
          invalid (fun () ->
              Storage.bind_buffers pass ~stage:Vertex [| shared |]);
          bind_graphics_pipeline pass pipeline;
          bind_samplers pass ~stage:Fragment [| (texture, sampler) |];
          invalid (fun () ->
              Storage.bind_buffers ~first_slot:1 pass ~stage:Vertex [| shared |]);
          invalid (fun () ->
              Storage.bind_buffers pass ~stage:Vertex [| foreign |]);
          invalid (fun () -> draw_primitives pass ~vertices:3);
          Storage.bind_buffers pass ~stage:Vertex [| shared |];
          invalid (fun () -> draw_primitives pass ~vertices:3);
          Storage.bind_buffers pass ~stage:Fragment [| stale |];
          release_buffer stale;
          invalid (fun () -> draw_primitives pass ~vertices:3);
          Storage.bind_buffers pass ~stage:Fragment [| fragment_data |];
          Gc.full_major ();
          draw_primitives pass ~vertices:3);
      with_color_pass commands ~target:indexed ~load:(Clear clear) (fun pass ->
          bind pass;
          bind_graphics_pipeline pass pipeline;
          bind_samplers pass ~stage:Fragment [| (texture, sampler) |];
          bind_index_buffer pass indices;
          invalid (fun () -> draw_indexed_primitives pass ~indices:3);
          Storage.bind_buffers pass ~stage:Vertex [| shared |];
          Storage.bind_buffers pass ~stage:Fragment [| fragment_data |];
          draw_indexed_primitives pass ~indices:3);
      release_buffer compute_view;
      with_color_pass commands ~target ~load:Load (fun pass ->
          bind_graphics_pipeline pass pipeline;
          invalid (fun () ->
              Storage.bind_buffers pass ~stage:Vertex [| shared |])));
  let expected = Color.rgb 61 103 91 in
  check
    (color_target_matches device target expected ~tolerance:1)
    "Graphics shaders read compute results and fragment storage directly";
  check
    (color_target_matches device indexed expected ~tolerance:1)
    "Indexed drawing also reads shader storage"

let triangle_vertex device =
  Gpu.create_shader device ~stage:Vertex ~format:Spirv
    (shader_code "triangle.vert.spv")

let triangle_fragment device =
  Gpu.create_shader device ~stage:Fragment ~format:Spirv ~entrypoint:"main"
    (shader_code "triangle.frag.spv")

let shader_checks device =
  let open Gpu in
  let code = shader_code "triangle.vert.spv" in
  let create ?entrypoint ?samplers ?uniform_buffers =
    create_shader device ~stage:Vertex ~format:Spirv ?entrypoint ?samplers
      ?uniform_buffers
  in
  invalid (fun () -> create ~samplers:(-1) code);
  invalid (fun () -> create ~samplers:17 code);
  invalid (fun () -> create ~uniform_buffers:(-1) code);
  invalid (fun () -> create ~uniform_buffers:5 code);
  invalid (fun () -> create "");
  invalid (fun () -> create "abcd");
  invalid (fun () -> create (code ^ "a"));
  invalid (fun () -> create ~entrypoint:"" code);
  invalid (fun () -> create ~entrypoint:"main\000x" code);
  let formats = shader_formats device in
  Option.iter
    (fun format ->
      invalid (fun () -> create_shader device ~stage:Vertex ~format code))
    (List.find_opt
       (fun format -> not (List.mem format formats))
       [ Dxbc; Dxil; Msl; Metallib ]);
  using release_shader (create code) (fun shader ->
      invalid (fun () -> destroy_device device);
      Domain.join
        (Domain.spawn (fun () -> invalid (fun () -> release_shader shader)));
      release_shader shader)

let with_triangle_shaders device f =
  using Gpu.release_shader (triangle_vertex device) (fun vertex ->
      using Gpu.release_shader (triangle_fragment device) (f vertex))

let triangle_pipeline device claim =
  with_triangle_shaders device (fun vertex fragment ->
      Gpu.create_swapchain_pipeline claim ~vertex ~fragment
        ~primitive:Triangle_list)

let wrong_pipeline_device device context claim ~clear =
  let open Gpu in
  using destroy_device
    (create_device ~driver:(driver device) context [ Spirv ])
    (fun other ->
      using release_shader (triangle_vertex other) (fun vertex ->
          using release_shader (triangle_fragment device) (fun fragment ->
              invalid (fun () ->
                  create_swapchain_pipeline claim ~vertex ~fragment
                    ~primitive:Triangle_list);
              invalid (fun () ->
                  create_graphics_pipeline device ~format:Rgba8_unorm ~vertex
                    ~fragment ~primitive:Triangle_list)));
      let pipeline =
        using Window.destroy
          (Window.create context ~title:"Other GPU window" ~w:64 ~h:48)
          (fun window ->
            using release_window
              (claim_window other window)
              (triangle_pipeline other))
      in
      using release_graphics_pipeline pipeline (fun pipeline ->
          invalid (fun () -> destroy_device other);
          using release_buffer
            (create_index_buffer other ~format:Uint16 ~size:4) (fun index ->
              with_render_pass device claim ~clear (fun _ pass ->
                  invalid (fun () -> bind_graphics_pipeline pass pipeline);
                  invalid (fun () -> bind_index_buffer pass index)))))

let wrong_pipeline_format device claim pipeline ~clear =
  let open Gpu in
  if supports_composition claim Sdr_linear then (
    set_swapchain_parameters claim ~composition:Sdr_linear ~present_mode:Vsync;
    Fun.protect
      ~finally:(fun () ->
        set_swapchain_parameters claim ~composition:Sdr ~present_mode:Vsync)
      (fun () ->
        with_render_pass device claim ~clear (fun _ pass ->
            invalid (fun () -> bind_graphics_pipeline pass pipeline))))

let triangle device context claim =
  let open Gpu in
  let clear = Color.rgb 18 24 36 in
  using release_graphics_pipeline (triangle_pipeline device claim)
    (fun pipeline ->
      wrong_pipeline_device device context claim ~clear;
      wrong_pipeline_format device claim pipeline ~clear;
      with_render_pass device claim ~clear (fun _ pass ->
          invalid (fun () -> draw_primitives pass ~vertices:3);
          Domain.join
            (Domain.spawn (fun () ->
                 invalid (fun () -> bind_graphics_pipeline pass pipeline);
                 invalid (fun () -> release_graphics_pipeline pipeline)));
          bind_graphics_pipeline pass pipeline;
          Gc.full_major ();
          invalid (fun () -> draw_primitives pass ~vertices:0);
          invalid (fun () -> draw_primitives ~instances:0 pass ~vertices:3);
          (if Sys.int_size > 32 then
             let overflow = Int64.to_int 4_294_967_296L in
             invalid (fun () -> draw_primitives pass ~vertices:overflow));
          draw_primitives pass ~vertices:3;
          end_render_pass pass;
          invalid (fun () -> bind_graphics_pipeline pass pipeline);
          invalid (fun () -> draw_primitives pass ~vertices:3));
      with_render_pass device claim ~clear (fun _ pass ->
          invalid (fun () -> draw_primitives pass ~vertices:3);
          bind_graphics_pipeline pass pipeline;
          draw_primitives ~instances:2 pass ~vertices:3;
          release_graphics_pipeline pipeline;
          invalid (fun () -> draw_primitives pass ~vertices:3);
          invalid (fun () -> bind_graphics_pipeline pass pipeline)))

let mesh_position = Gpu.{ location = 0; format = Float32x2; offset = 0 }

let mesh_layout : Gpu.vertex_layout =
  {
    stride = 12;
    attributes =
      [ mesh_position; { location = 1; format = Unorm8x4; offset = 8 } ];
  }

let with_mesh_shaders device f =
  let open Gpu in
  using release_shader
    (create_shader device ~stage:Vertex ~format:Spirv
       (shader_code "mesh.vert.spv"))
    (fun vertex ->
      using release_shader
        (create_shader device ~stage:Fragment ~format:Spirv
           (shader_code "mesh.frag.spv"))
        (f vertex))

let mesh_pipeline device claim =
  let open Gpu in
  let layout = mesh_layout and position = mesh_position in
  with_mesh_shaders device (fun vertex fragment ->
      let create vertex_layout =
        create_swapchain_pipeline ~vertex_layout claim ~vertex ~fragment
          ~primitive:Triangle_list
      in
      List.iter
        (fun bad -> invalid (fun () -> create bad))
        [
          { layout with stride = 10 };
          { layout with stride = 2052 };
          { layout with attributes = [] };
          { layout with attributes = [ position; position ] };
          { layout with attributes = [ { position with location = 16 } ] };
          { layout with attributes = [ { position with offset = 2 } ] };
          { layout with attributes = [ { position with offset = 8 } ] };
        ];
      create layout)

let mesh_vertices ?color () =
  let vertices = Bytes.make 36 '\255' in
  List.iteri
    (fun i (x, y) ->
      Bytes.set_int32_ne vertices (i * 12) (Int32.bits_of_float x);
      Bytes.set_int32_ne vertices ((i * 12) + 4) (Int32.bits_of_float y);
      let offset = (i * 12) + 8 in
      match color with
      | None -> Bytes.set_uint8 vertices (offset + i) 32
      | Some Color.{ r; g; b; a } ->
          List.iteri
            (fun j byte -> Bytes.set_uint8 vertices (offset + j) byte)
            [ r; g; b; a ])
    [ (-0.75, -0.75); (0.75, -0.75); (0., 0.75) ];
  vertices

let mesh_indices = function
  | Gpu.Uint16 ->
      let bytes = Bytes.make 12 '\000' in
      for i = 0 to 2 do
        Bytes.set_uint16_ne bytes (4 + (2 * i)) i
      done;
      (bytes, 2, 1)
  | Gpu.Uint32 ->
      let bytes = Bytes.make 16 '\000' in
      for i = 0 to 2 do
        Bytes.set_int32_ne bytes (4 + (4 * i)) (Int32.of_int i)
      done;
      (bytes, 4, 0)

let mesh_frame device claim pipeline format =
  let open Gpu in
  let clear = Color.rgb 18 24 36 in
  let vertices = mesh_vertices () in
  let indices, index_offset, first_index = mesh_indices format in
  let vertex_size = Bytes.length vertices
  and index_size = Bytes.length indices in
  let data = packed_bytes (Bytes.cat vertices indices) in
  using release_buffer
    (create_vertex_buffer device ~size:(4 + vertex_size))
    (fun vertex ->
      using release_buffer (create_index_buffer device ~format ~size:index_size)
        (fun index ->
          let record commands =
            using release_upload_buffer
              (create_upload_buffer device ~size:(vertex_size + index_size))
              (fun src ->
                write_upload_buffer src data;
                with_copy_pass commands (fun pass ->
                    invalid (fun () ->
                        begin_swapchain_render_pass commands claim ~clear);
                    upload_to_buffer ~dst_offset:4 pass ~src ~dst:vertex
                      ~size:vertex_size;
                    upload_to_buffer ~src_offset:vertex_size ~cycle:true pass
                      ~src ~dst:index ~size:index_size))
          in
          with_render_pass ~record device claim ~clear (fun _ pass ->
              let draw () =
                draw_indexed_primitives ~first_index pass ~indices:3
              in
              invalid draw;
              bind_graphics_pipeline pass pipeline;
              invalid (fun () -> draw_primitives pass ~vertices:3);
              invalid (fun () -> bind_vertex_buffer ~offset:2 pass vertex);
              invalid (fun () ->
                  bind_vertex_buffer ~offset:vertex_size pass vertex);
              bind_vertex_buffer ~offset:4 pass vertex;
              invalid (fun () -> draw_primitives pass ~vertices:4);
              draw_primitives pass ~vertices:3;
              invalid draw;
              invalid (fun () -> bind_index_buffer ~offset:1 pass index);
              invalid (fun () ->
                  bind_index_buffer ~offset:index_size pass index);
              bind_index_buffer ~offset:index_offset pass index;
              Gc.full_major ();
              invalid (fun () ->
                  draw_indexed_primitives ~first_index:4 pass ~indices:3);
              draw ();
              bind_graphics_pipeline pass pipeline;
              invalid draw;
              bind_vertex_buffer ~offset:4 pass vertex;
              draw ();
              release_buffer index;
              invalid draw;
              invalid (fun () -> bind_index_buffer pass index);
              release_buffer vertex;
              invalid (fun () -> draw_primitives pass ~vertices:3);
              invalid (fun () -> bind_vertex_buffer pass vertex))))

let mesh device claim =
  using Gpu.release_graphics_pipeline (mesh_pipeline device claim)
    (fun pipeline ->
      mesh_frame device claim pipeline Gpu.Uint16;
      mesh_frame device claim pipeline Gpu.Uint32)

let instanced_geometry device context claim =
  let open Gpu in
  let attr location format offset = { location; format; offset } in
  let layout input_rate stride attributes =
    { layout = { stride; attributes }; input_rate }
  in
  let points = layout Per_vertex 8 [ attr 0 Float32x2 0 ] in
  let colors = layout Per_vertex 4 [ attr 1 Unorm8x4 0 ] in
  let instances =
    layout Per_instance 8 [ attr 2 Float32 0; attr 3 Unorm8x4 4 ]
  in
  let layouts = [ points; colors; instances ] in
  let@ vertex =
    using release_shader
      (create_shader device ~stage:Vertex ~format:Spirv
         (shader_code "instanced.vert.spv"))
  in
  let@ fragment =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv
         (shader_code "mesh.frag.spv"))
  in
  let pipeline ?vertex_layout vertex_layouts =
    create_graphics_pipeline ?vertex_layout ~vertex_layouts device
      ~format:Rgba8_unorm ~vertex ~fragment ~primitive:Triangle_list
  in
  invalid (fun () -> pipeline ~vertex_layout:points.layout layouts);
  invalid (fun () -> pipeline [ points; points ]);
  invalid (fun () -> pipeline [ layout Per_instance 8 [] ]);
  invalid (fun () ->
      pipeline
        (List.init 17 (fun i -> layout Per_vertex 4 [ attr i Float32 0 ])));
  let@ pipeline = using release_graphics_pipeline (pipeline layouts) in
  let@ window_pipeline =
    using release_graphics_pipeline
      (create_swapchain_pipeline ~vertex_layouts:layouts claim ~vertex ~fragment
         ~primitive:Triangle_list)
  in
  let@ small_pipeline =
    using release_graphics_pipeline (mesh_pipeline device claim)
  in
  let pack_positions () =
    let bytes = Bytes.make 52 '\000' in
    List.iteri
      (fun i (x, y) ->
        Bytes.set_int32_ne bytes (4 + (8 * i)) (Int32.bits_of_float x);
        Bytes.set_int32_ne bytes (8 + (8 * i)) (Int32.bits_of_float y))
      [ (-0.5, -1.); (0.5, -1.); (-0.5, 1.); (0.5, -1.); (0.5, 1.); (-0.5, 1.) ];
    bytes
  in
  let pack_instances () =
    let bytes = Bytes.make 20 '\000' in
    Bytes.set_int32_ne bytes 4 (Int32.bits_of_float (-0.5));
    Bytes.blit_string "\255\000\000\255" 0 bytes 8 4;
    Bytes.set_int32_ne bytes 12 (Int32.bits_of_float 0.5);
    Bytes.blit_string "\000\255\000\255" 0 bytes 16 4;
    bytes
  in
  let buffer size = using release_buffer (create_vertex_buffer device ~size) in
  let@ points = buffer 52 in
  let@ colors = buffer 28 in
  let@ instances = buffer 20 in
  let@ small = buffer 36 in
  let@ indices =
    using release_buffer (create_index_buffer device ~format:Uint16 ~size:12)
  in
  let@ target =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:8 ~h:4)
  in
  let load = Clear (Color.rgb 0 0 0) in
  submit_gpu device (fun commands ->
      let@ src =
        using release_upload_buffer (create_upload_buffer device ~size:52)
      in
      with_copy_pass commands (fun pass ->
          let upload dst data =
            write_upload_buffer src (packed_bytes data);
            upload_to_buffer pass ~src ~dst ~size:(Bytes.length data)
          in
          upload points (pack_positions ());
          upload colors (Bytes.make 28 '\255');
          upload instances (pack_instances ());
          upload small (mesh_vertices ());
          let index_data = Bytes.make 12 '\000' in
          for i = 0 to 5 do
            Bytes.set_uint16_ne index_data (i * 2) i
          done;
          upload indices index_data));
  let bindings = [| (points, 4); (colors, 4); (instances, 4) |] in
  let@ other =
    using destroy_device
      (create_device ~driver:(driver device) context [ Spirv ])
  in
  let@ foreign = using release_buffer (create_vertex_buffer other ~size:32) in
  submit_gpu device (fun commands ->
      with_color_pass commands ~target ~load (fun pass ->
          let draw () = draw_primitives ~instances:2 pass ~vertices:6 in
          let indexed instances =
            draw_indexed_primitives ~instances pass ~indices:6
          in
          invalid (fun () -> bind_vertex_buffers pass bindings);
          bind_graphics_pipeline pass pipeline;
          invalid draw;
          bind_vertex_buffer ~slot:2 ~offset:4 pass instances;
          invalid draw;
          invalid (fun () -> bind_vertex_buffer ~slot:3 pass points);
          invalid (fun () -> bind_vertex_buffer ~slot:1 ~offset:1 pass colors);
          invalid (fun () ->
              bind_vertex_buffer ~slot:2 ~offset:16 pass instances);
          invalid (fun () -> bind_vertex_buffers ~first_slot:(-1) pass bindings);
          invalid (fun () -> bind_vertex_buffers ~first_slot:1 pass bindings);
          invalid (fun () -> bind_vertex_buffers pass [| (foreign, 0) |]);
          bind_vertex_buffers ~first_slot:3 pass [||];
          bind_vertex_buffers pass bindings;
          bindings.(2) <- (foreign, 0);
          invalid (fun () ->
              bind_vertex_buffers pass [| (points, 44); (colors, 28) |]);
          invalid (fun () -> draw_primitives pass ~vertices:7);
          invalid (fun () -> draw_primitives ~instances:3 pass ~vertices:6);
          Gc.compact ();
          draw ();
          bind_index_buffer pass indices;
          invalid (fun () -> indexed 3);
          indexed 2;
          bind_graphics_pipeline pass pipeline;
          invalid (fun () -> indexed 2)));
  check
    (image_matches device target (fun x _ ->
         if x < 4 then Color.rgb 255 0 0 else Color.rgb 0 255 0))
    "Instanced buffers draw red and green halves";
  with_render_pass device claim ~clear:(Color.rgb 0 0 0) (fun _ pass ->
      bind_graphics_pipeline pass window_pipeline;
      bind_vertex_buffers pass [| (points, 4); (colors, 4); (instances, 4) |];
      draw_primitives ~instances:2 pass ~vertices:6;
      release_buffer instances;
      invalid (fun () -> draw_primitives ~instances:2 pass ~vertices:6);
      bind_graphics_pipeline pass small_pipeline;
      bind_vertex_buffer pass small;
      draw_primitives pass ~vertices:3)

let blending device claim =
  let open Gpu in
  let rgba = Color.rgba in
  let source = rgba 128 48 96 144 in
  let clear = rgba 40 136 80 112 in
  let data = packed_bytes (mesh_vertices ~color:source ()) in
  let size = Bigarray.Array1.dim data in
  let equation src dst op : Blend_mode.equation = { src; dst; op } in
  let blend color alpha : Blend.t = { color; alpha } in
  using release_buffer (create_vertex_buffer device ~size) (fun vertices ->
      submit_gpu device (fun commands ->
          using release_upload_buffer (create_upload_buffer device ~size)
            (fun src ->
              write_upload_buffer src data;
              with_copy_pass commands (fun pass ->
                  upload_to_buffer pass ~src ~dst:vertices ~size)));
      using release_texture (create_color_target device claim) (fun target ->
          with_mesh_shaders device (fun vertex fragment ->
              let expect ?blend ?color_write_mask label color =
                using release_graphics_pipeline
                  (create_swapchain_pipeline ~vertex_layout:mesh_layout ?blend
                     ?color_write_mask claim ~vertex ~fragment
                     ~primitive:Triangle_list) (fun pipeline ->
                    submit_gpu device (fun commands ->
                        with_color_pass commands ~target ~load:(Clear clear)
                          (fun pass ->
                            bind_graphics_pipeline pass pipeline;
                            bind_vertex_buffer pass vertices;
                            draw_primitives pass ~vertices:3)));
                (* Blending in an 8-bit target can differ by one rounding unit. *)
                let tolerance = if Option.is_some blend then 1 else 0 in
                check
                  (color_target_matches device target color ~tolerance)
                  label
              in
              expect "GPU replace by default" source;
              expect ~blend:Blend.straight_alpha "GPU straight alpha"
                (rgba 90 86 89 193);
              expect ~blend:Blend.premultiplied_alpha "GPU premultiplied alpha"
                (rgba 145 107 131 193);
              expect ~blend:Blend.additive "GPU additive" (rgba 112 163 134 112);
              expect ~blend:Blend.modulate "GPU modulate" (rgba 20 26 30 112);
              expect ~blend:Blend.multiply "GPU multiply" (rgba 37 85 65 112);
              expect
                ~blend:
                  (blend
                     (equation One Dst_alpha Subtract)
                     (equation One_minus_src_color One Reverse_subtract))
                "GPU separate subtraction equations" (rgba 110 0 61 49);
              expect
                ~blend:
                  (blend
                     (equation One_minus_dst_color One_minus_src_color Sum)
                     (equation Dst_color One_minus_dst_alpha Sum))
                "GPU inverse color and alpha factors" (rgba 128 133 116 126);
              expect
                ~blend:
                  (blend
                     (equation Zero Zero Minimum)
                     (equation Zero Zero Maximum))
                "GPU min and max ignore factors" (rgba 40 48 80 144);
              expect ~color_write_mask:[ Red; Blue ] "GPU mask without blending"
                (rgba 128 136 96 112);
              expect ~blend:Blend.straight_alpha
                ~color_write_mask:[ Green; Alpha ] "GPU mask with blending"
                (rgba 40 86 80 193);
              expect ~color_write_mask:[]
                "GPU empty mask preserves the clear color" clear)))

let resource_pipeline device ~format =
  let open Gpu in
  using release_shader
    (create_shader device ~stage:Vertex ~format:Spirv ~samplers:1
       ~uniform_buffers:1
       (shader_code "resources.vert.spv"))
    (fun vertex ->
      using release_shader
        (create_shader device ~stage:Fragment ~format:Spirv ~samplers:2
           ~uniform_buffers:1
           (shader_code "resources.frag.spv"))
        (fun fragment ->
          create_graphics_pipeline device ~format ~vertex ~fragment
            ~primitive:Triangle_list))

let wrong_sampler_device device context claim pipeline texture sampler =
  let open Gpu in
  using destroy_device
    (create_device ~driver:(driver device) context [ Spirv ])
    (fun other ->
      using release_sampler (create_sampler other ~filter:Nearest) (fun s ->
          using release_texture (create_sampled_texture other ~w:2 ~h:2)
            (fun t ->
              with_render_pass device claim ~clear:(Color.rgb 0 0 0)
                (fun _ pass ->
                  bind_graphics_pipeline pass pipeline;
                  invalid (fun () ->
                      bind_samplers pass ~stage:Vertex [| (t, sampler) |]);
                  invalid (fun () ->
                      bind_samplers pass ~stage:Vertex [| (texture, s) |])))))

let uniform_coordinates x y u v =
  let bytes = Bytes.create 16 in
  List.iteri
    (fun i f -> Bytes.set_int32_ne bytes (4 * i) (Int32.bits_of_float f))
    [ x; y; u; v ];
  packed_bytes bytes

let compute_images device =
  let open Gpu in
  let module Images = Compute.Images in
  let format = Rgba8_unorm in
  let supports usage = Images.supports_format device ~format ~usage in
  if not (supports Storage && supports Sampled_output) then
    Printf.eprintf
      "Skipping compute images: RGBA8 image usages are not supported\n%!"
  else
    let w = 3 and h = 2 in
    let with_image usage f =
      using
        (fun image -> release_texture (Images.as_texture image))
        (Images.create device ~format ~usage ~w ~h)
        f
    in
    let@ source = with_image Storage in
    let@ output = with_image Sampled_output in
    let source_texture = Images.as_texture source in
    let output_texture = Images.as_texture output in
    check (texture_size output_texture = (w, h)) "Compute image size";
    check (texture_format output_texture = format) "Compute image format";
    invalid (fun () -> Images.create device ~format ~usage:Storage ~w:0 ~h);
    let@ paint = using release_buffer (Compute.create_buffer device ~size:16) in
    let@ upload =
      using release_upload_buffer (create_upload_buffer device ~size:16)
    in
    let params = Bytes.create 16 in
    List.iteri
      (fun i n -> Bytes.set_int32_ne params (4 * i) (Int32.of_int n))
      [ 31; 73; 129; 255 ];
    write_upload_buffer upload (packed_bytes params);
    let@ args =
      using release_buffer (Compute.create_indirect_buffer device ~size:12)
    in
    let@ args_upload =
      using release_upload_buffer (create_upload_buffer device ~size:12)
    in
    let counts = Bytes.create 12 in
    List.iteri (fun i n -> Bytes.set_int32_ne counts (4 * i) n) [ 2l; 1l; 1l ];
    write_upload_buffer args_upload (packed_bytes counts);
    let fill_code = shader_code "image_fill.comp.spv" in
    invalid (fun () ->
        Images.create_pipeline device ~format:Spirv ~threads:(2, 2, 1)
          ~write_only_images:9 fill_code);
    let@ fill =
      using Images.release_pipeline
        (Images.create_pipeline device ~format:Spirv ~threads:(2, 2, 1)
           ~read_only_buffers:1 ~write_only_images:1 fill_code)
    in
    let@ transform =
      using Images.release_pipeline
        (Images.create_pipeline device ~format:Spirv ~threads:(2, 2, 1)
           ~read_only_images:1 ~write_only_images:1
           (shader_code "image_transform.comp.spv"))
    in
    let@ vertex =
      using release_shader
        (create_shader device ~stage:Vertex ~format:Spirv ~samplers:1
           ~uniform_buffers:1
           (shader_code "resources.vert.spv"))
    in
    let@ fragment =
      using release_shader
        (create_shader device ~stage:Fragment ~format:Spirv ~samplers:2
           ~uniform_buffers:1
           (shader_code "resources.frag.spv"))
    in
    let@ pipeline =
      using release_graphics_pipeline
        (create_graphics_pipeline device ~format ~vertex ~fragment
           ~primitive:Triangle_list)
    in
    let@ sampler =
      using release_sampler (create_sampler device ~filter:Nearest)
    in
    let@ rendered =
      using release_texture
        (create_texture device ~format ~usage:Color_target ~w ~h)
    in
    let groups = (2, 1, 1) in
    submit_gpu device (fun commands ->
        invalid (fun () ->
            begin_render_pass commands ~target:output_texture ~load:Dont_care);
        with_copy_pass commands (fun pass ->
            upload_to_buffer pass ~src:upload ~dst:paint ~size:16;
            upload_to_buffer pass ~src:args_upload ~dst:args ~size:12);
        invalid (fun () ->
            Images.dispatch commands fill ~read_images:[||] ~write_images:[||]
              ~reads:[| paint |] ~writes:[||] ~groups);
        Images.dispatch commands fill ~read_images:[||]
          ~write_images:[| Images.write source |]
          ~reads:[| paint |] ~writes:[||] ~groups;
        invalid (fun () ->
            Images.dispatch commands transform ~read_images:[| source |]
              ~write_images:[| Images.write source |]
              ~reads:[||] ~writes:[||] ~groups);
        Images.dispatch_indirect commands transform ~read_images:[| source |]
          ~write_images:[| Images.write ~cycle:true output |]
          ~reads:[||] ~writes:[||] ~args;
        let coords = uniform_coordinates 0.5 0.5 0.5 0.5 in
        with_color_pass commands ~target:rendered
          ~load:(Clear (Color.rgb 0 0 0))
          (fun pass ->
            bind_graphics_pipeline pass pipeline;
            invalid (fun () ->
                bind_samplers pass ~stage:Vertex [| (source_texture, sampler) |]);
            bind_samplers pass ~stage:Vertex [| (output_texture, sampler) |];
            bind_samplers pass ~stage:Fragment
              [| (output_texture, sampler); (output_texture, sampler) |];
            push_uniform_data commands ~stage:Vertex ~slot:0
              (uniform_coordinates 0.5 0.5 0. 0.);
            push_uniform_data commands ~stage:Fragment ~slot:0 coords;
            draw_primitives pass ~vertices:3));
    check
      (color_target_matches device source_texture (Color.rgb 31 73 129)
         ~tolerance:1)
      "A compute shader writes an image from a storage buffer";
    check
      (color_target_matches device output_texture (Color.rgb 129 31 182)
         ~tolerance:1)
      "A later compute dispatch reads the image and writes a sampleable result";
    check
      (color_target_matches device rendered (Color.rgb 129 129 129) ~tolerance:1)
      "Graphics shaders sample the compute output without a copy";
    release_texture output_texture;
    using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
        invalid (fun () ->
            Images.dispatch commands transform ~read_images:[| source |]
              ~write_images:[| Images.write output |]
              ~reads:[||] ~writes:[||] ~groups))

let depth_targets device context =
  let open Gpu in
  let format = Depth.D16_unorm in
  check (Depth.supports_format device format) "D16 depth support";
  List.iter
    (fun (w, h) -> invalid (fun () -> Depth.create_target device ~format ~w ~h))
    [ (0, 1); (1, -1); (16385, 1) ];
  List.iter
    (fun format ->
      if Depth.supports_format device format then
        using Depth.release_target
          (Depth.create_target device ~format ~w:4 ~h:2) (fun depth ->
            check (Depth.target_format depth = format) "Depth target format";
            check (Depth.target_size depth = (4, 2)) "Depth target size";
            invalid (fun () -> destroy_device device)))
    Depth.[ D16_unorm; D24_unorm; D32_float ];
  let@ depth =
    using Depth.release_target (Depth.create_target device ~format ~w:4 ~h:2)
  in
  let@ color =
    using release_texture
      (create_texture device ~mip_levels:2 ~format:Rgba8_unorm
         ~usage:Color_target ~w:8 ~h:4)
  in
  let@ other =
    using destroy_device
      (create_device ~driver:(driver device) context (shader_formats device))
  in
  let@ foreign =
    using Depth.release_target (Depth.create_target other ~format ~w:4 ~h:2)
  in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  let start ?mip_level ?depth_load depth =
    Depth.begin_render_pass ?mip_level ?depth_load commands ~target:color
      ~load:(Clear (Color.rgb 0 0 0))
      ~depth
  in
  invalid (fun () -> start depth);
  invalid (fun () -> start ~mip_level:1 foreign);
  List.iter
    (fun value ->
      invalid (fun () -> start ~mip_level:1 ~depth_load:(Clear value) depth))
    [ -0.125; 1.125; nan; infinity ];
  Domain.join
    (Domain.spawn (fun () -> invalid (fun () -> Depth.release_target depth)));
  using end_render_pass (start ~mip_level:1 depth) (fun pass ->
      Gc.full_major ();
      check (render_pass_size pass = (4, 2)) "Depth matches the color mip level";
      invalid (fun () -> Depth.release_target depth);
      invalid (fun () -> release_texture color);
      invalid (fun () -> cancel_command_buffer commands);
      end_render_pass pass);
  Depth.release_target depth;
  invalid (fun () -> Depth.target_size depth);
  invalid (fun () -> Depth.target_format depth);
  invalid (fun () -> start ~mip_level:1 depth);
  using release_fence (submit_and_acquire_fence commands) wait_fence

let depth_vertex device =
  Gpu.create_shader device ~stage:Vertex ~format:Spirv ~uniform_buffers:1
    (shader_code "depth.vert.spv")

let depth_fragment device =
  Gpu.create_shader device ~stage:Fragment ~format:Spirv
    (shader_code "mesh.frag.spv")

let draw_depth commands pass pipeline uniforms =
  let open Gpu in
  bind_graphics_pipeline pass pipeline;
  push_uniform_data commands ~stage:Vertex ~slot:0 uniforms;
  draw_primitives pass ~vertices:3

let depth_rendering device =
  let open Gpu in
  let black = Color.rgb 0 0 0 and red = Color.rgb 255 0 0 in
  let blue = Color.rgb 0 0 255 in
  let format = Rgba8_unorm and depth_format = Depth.D16_unorm in
  let@ color =
    using release_texture
      (create_texture device ~format ~usage:Color_target ~w:4 ~h:4)
  in
  let@ depth =
    using Depth.release_target
      (Depth.create_target device ~format:depth_format ~w:4 ~h:4)
  in
  let@ vertex = using release_shader (depth_vertex device) in
  let@ fragment = using release_shader (depth_fragment device) in
  let pipeline ?test ?write depth_format =
    Depth.create_graphics_pipeline ?test ?write device ~format ~depth_format
      ~vertex ~fragment ~primitive:Triangle_list
  in
  invalid (fun () -> pipeline ~test:Disabled ~write:true depth_format);
  let@ solid = using release_graphics_pipeline (pipeline depth_format) in
  let@ read_only =
    using release_graphics_pipeline (pipeline ~write:false depth_format)
  in
  let@ overlay =
    using release_graphics_pipeline (pipeline ~test:Disabled depth_format)
  in
  let@ no_depth =
    using release_graphics_pipeline
      (create_graphics_pipeline device ~format ~vertex ~fragment
         ~primitive:Triangle_list)
  in
  let run ?depth_load ?depth_store f =
    submit_gpu device (fun commands ->
        using end_render_pass
          (Depth.begin_render_pass ?depth_load ?depth_store commands
             ~target:color ~load:(Clear black) ~depth)
          (f commands))
  in
  let expect c message =
    check (color_target_matches device color c ~tolerance:0) message
  in
  let near = uniform_coordinates 0.25 1. 0. 0. in
  let far = uniform_coordinates 0.75 0. 0. 1. in
  let closer = uniform_coordinates 0.125 0. 1. 0. in
  let middle = uniform_coordinates 0.1875 0. 0. 1. in
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:color ~load:(Clear black) (fun pass ->
          invalid (fun () -> bind_graphics_pipeline pass solid)));
  let other_formats = Depth.[ D24_unorm; D32_float ] in
  (match List.find_opt (Depth.supports_format device) other_formats with
  | None -> ()
  | Some format ->
      using release_graphics_pipeline (pipeline format) (fun mismatch ->
          run (fun _ pass ->
              invalid (fun () -> bind_graphics_pipeline pass mismatch))));
  List.iter
    (fun (first, second) ->
      run ~depth_store:Store (fun commands pass ->
          invalid (fun () -> bind_graphics_pipeline pass no_depth);
          draw_depth commands pass solid first;
          draw_depth commands pass solid second);
      expect red "Near pixels win in both draw orders")
    [ (near, far); (far, near) ];
  run ~depth_load:Load ~depth_store:Store (fun commands pass ->
      draw_depth commands pass read_only far);
  expect black "Load stored depth and test it without writes";
  run ~depth_load:Load (fun commands pass ->
      draw_depth commands pass read_only closer;
      draw_depth commands pass solid middle);
  expect blue "Read-only draws leave depth unchanged";
  run ~depth_load:(Clear 0.125) (fun commands pass ->
      draw_depth commands pass solid near);
  expect black "Clear to a depth other than one";
  run (fun commands pass ->
      draw_depth commands pass solid near;
      draw_depth commands pass overlay far);
  expect blue "A depth-disabled overlay draws in the depth pass";
  using release_graphics_pipeline (pipeline ~test:Greater depth_format)
    (fun reversed ->
      run ~depth_load:(Clear 0.) (fun commands pass ->
          draw_depth commands pass reversed far;
          draw_depth commands pass reversed near);
      expect blue "Greater selects the larger depth")

let depth_window device claim =
  let open Gpu in
  let clear = Color.rgb 0 0 0 and depth_format = Depth.D16_unorm in
  let with_depth ~w ~h =
    using Depth.release_target
      (Depth.create_target device ~format:depth_format ~w ~h)
  in
  let with_commands f =
    using cancel_command_buffer (acquire_command_buffer device) f
  in
  let w, h =
    with_depth ~w:1 ~h:1 (fun depth ->
        with_commands (fun commands ->
            match
              Depth.begin_swapchain_render_pass commands claim ~clear ~depth
            with
            | Resize_depth (w, h) ->
                check (w > 1 && h > 1) "Resize reports actual window size";
                invalid (fun () -> submit_command_buffer commands);
                (w, h)
            | No_image -> failwith "No image for the depth resize test"
            | Pass pass ->
                end_render_pass pass;
                submit_command_buffer commands;
                failwith "An undersized depth target was accepted"))
  in
  let@ depth = with_depth ~w ~h in
  let@ commands = with_commands in
  match Depth.begin_swapchain_render_pass commands claim ~clear ~depth with
  | No_image -> failwith "No image for depth drawing"
  | Resize_depth _ -> failwith "The replacement depth target should fit"
  | Pass pass ->
      Fun.protect
        ~finally:(fun () ->
          end_render_pass pass;
          using release_fence (submit_and_acquire_fence commands) wait_fence)
        (fun () ->
          Gc.full_major ();
          check (render_pass_size pass = (w, h)) "Window depth pass size";
          invalid (fun () -> Depth.release_target depth);
          if List.mem Spirv (shader_formats device) then
            let@ vertex = using release_shader (depth_vertex device) in
            let@ fragment = using release_shader (depth_fragment device) in
            let@ pipeline =
              using release_graphics_pipeline
                (Depth.create_swapchain_pipeline claim ~depth_format ~vertex
                   ~fragment ~primitive:Triangle_list)
            in
            draw_depth commands pass pipeline
              (uniform_coordinates 0.25 1. 0. 0.))

let multisample_color device context ~format ~samples =
  let open Gpu in
  let clear = Color.rgb 0 0 0 in
  let w = 16 and h = 16 in
  invalid (fun () -> Multisample.create_target device ~format ~samples ~w:0 ~h);
  let@ target =
    using Multisample.release_target
      (Multisample.create_target device ~format ~samples ~w ~h)
  in
  check (Multisample.target_size target = (w, h)) "Multisample target size";
  check (Multisample.target_depth_format target = None) "Color-only target";
  invalid (fun () -> destroy_device device);
  let with_texture device ~format ~usage ~w =
    using release_texture (create_texture device ~format ~usage ~w ~h)
  in
  let@ resolve = with_texture device ~format ~usage:Sampled_color_target ~w in
  let@ copy = with_texture device ~format ~usage:Color_target ~w in
  let@ other =
    using destroy_device
      (create_device ~driver:(driver device) context (shader_formats device))
  in
  let@ foreign = with_texture other ~format ~usage:Color_target ~w in
  let@ narrow = with_texture device ~format ~usage:Color_target ~w:(w - 1) in
  let@ wrong_format =
    with_texture device ~format:Bgra8_unorm ~usage:Color_target ~w
  in
  let@ sampled = with_texture device ~format ~usage:Sampled ~w in
  let@ vertex = using release_shader (triangle_vertex device) in
  let@ fragment = using release_shader (triangle_fragment device) in
  let make_pipeline ?test target =
    Multisample.create_graphics_pipeline ?test target ~vertex ~fragment
      ~primitive:Triangle_list
  in
  invalid (fun () -> make_pipeline ~test:Disabled target);
  let@ multisample = using release_graphics_pipeline (make_pipeline target) in
  let@ single =
    using release_graphics_pipeline
      (create_graphics_pipeline device ~format ~vertex ~fragment
         ~primitive:Triangle_list)
  in
  let@ sample_vertex =
    using release_shader
      (create_shader device ~stage:Vertex ~format:Spirv ~samplers:1
         ~uniform_buffers:1
         (shader_code "resources.vert.spv"))
  in
  let@ sample_fragment =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv ~samplers:2
         ~uniform_buffers:1
         (shader_code "resources.frag.spv"))
  in
  let@ sample_pipeline =
    using release_graphics_pipeline
      (Multisample.create_graphics_pipeline target ~vertex:sample_vertex
         ~fragment:sample_fragment ~primitive:Triangle_list)
  in
  let@ sampler =
    using release_sampler (create_sampler device ~filter:Nearest)
  in
  let start ?clear_depth commands resolve =
    Multisample.begin_render_pass ?clear_depth commands ~target ~resolve ~clear
  in
  submit_gpu device (fun commands ->
      List.iter
        (fun texture -> invalid (fun () -> start commands texture))
        [ foreign; narrow; wrong_format; sampled ];
      invalid (fun () -> start ~clear_depth:1. commands resolve);
      using end_render_pass (start commands resolve) (fun pass ->
          Gc.full_major ();
          check (render_pass_size pass = (w, h)) "Resolved pass size";
          invalid (fun () -> Multisample.release_target target);
          invalid (fun () -> release_texture resolve);
          invalid (fun () -> bind_graphics_pipeline pass single);
          bind_graphics_pipeline pass sample_pipeline;
          invalid (fun () ->
              bind_samplers pass ~stage:Vertex [| (resolve, sampler) |]);
          bind_graphics_pipeline pass multisample;
          draw_primitives pass ~vertices:3);
      Multisample.release_target target;
      invalid (fun () -> Multisample.target_size target);
      invalid (fun () -> start commands resolve);
      blit_texture commands ~src:(texture_region resolve)
        ~dst:(texture_region copy) ~load:Dont_care);
  let pixels =
    gpu_texture_data device (texture_region copy) ~size:(4 * w * h)
  in
  let clear_pixels = ref 0 and full_pixels = ref 0 and partial_pixels = ref 0 in
  for pixel = 0 to (w * h) - 1 do
    let blue = pixels.{(4 * pixel) + 2} in
    if blue = 0 then incr clear_pixels
    else if blue = 255 then incr full_pixels
    else incr partial_pixels;
    check (pixels.{(4 * pixel) + 3} = 255) "Resolved color stays opaque"
  done;
  check
    (!clear_pixels > 0 && !full_pixels > 0 && !partial_pixels > 0)
    "Resolve preserves partial coverage through a later blit";
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:resolve ~load:(Clear clear) (fun pass ->
          invalid (fun () -> bind_graphics_pipeline pass multisample)))

let multisample_depth device ~format ~samples ~depth_format =
  let open Gpu in
  let black = Color.rgb 0 0 0 and red = Color.rgb 255 0 0 in
  let@ target =
    using Multisample.release_target
      (Multisample.create_target device ~format ~samples ~depth_format ~w:4 ~h:4)
  in
  check
    (Multisample.target_depth_format target = Some depth_format)
    "Multisample depth format";
  let@ resolve =
    using release_texture
      (create_texture device ~format ~usage:Color_target ~w:4 ~h:4)
  in
  let@ vertex = using release_shader (depth_vertex device) in
  let@ fragment = using release_shader (depth_fragment device) in
  let@ pipeline =
    using release_graphics_pipeline
      (Multisample.create_graphics_pipeline target ~vertex ~fragment
         ~primitive:Triangle_list)
  in
  let near = uniform_coordinates 0.25 1. 0. 0. in
  let far = uniform_coordinates 0.75 0. 0. 1. in
  let draw ?clear_depth first second =
    submit_gpu device (fun commands ->
        let start ?clear_depth () =
          Multisample.begin_render_pass ?clear_depth commands ~target ~resolve
            ~clear:black
        in
        invalid (fun () -> start ~clear_depth:nan ());
        using end_render_pass (start ?clear_depth ()) (fun pass ->
            draw_depth commands pass pipeline first;
            draw_depth commands pass pipeline second))
  in
  List.iter
    (fun (first, second) ->
      draw first second;
      check
        (color_target_matches device resolve red ~tolerance:0)
        "Resolve preserves occlusion in either draw order")
    [ (near, far); (far, near) ];
  draw ~clear_depth:0. near far;
  check
    (color_target_matches device resolve black ~tolerance:0)
    "Clear depth controls multisample occlusion"

let multisampling device context =
  let open Gpu in
  let format = Rgba8_unorm in
  let counts = Multisample.[ Four; Two; Eight ] in
  let supported = Multisample.supports_color_format device ~format in
  List.iter
    (fun samples ->
      if not (supported ~samples) then
        match Multisample.create_target device ~format ~samples ~w:1 ~h:1 with
        | exception Error _ -> ()
        | target ->
            Multisample.release_target target;
            failwith "An unsupported sample count was accepted")
    counts;
  let counts = List.filter (fun samples -> supported ~samples) counts in
  match counts with
  | [] ->
      Printf.eprintf "Skipping multisample draws: No supported sample count\n%!"
  | samples :: _ -> (
      multisample_color device context ~format ~samples;
      let formats = Depth.[ D16_unorm; D24_unorm; D32_float ] in
      let depth =
        List.find_map
          (fun samples ->
            List.find_opt
              (fun format ->
                Multisample.supports_depth_format device ~format ~samples)
              formats
            |> Option.map (fun depth_format -> (samples, depth_format)))
          counts
      in
      match depth with
      | None ->
          Printf.eprintf "Skipping multisample depth: No supported format\n%!"
      | Some (samples, depth_format) ->
          multisample_depth device ~format ~samples ~depth_format)

let multisample_window device context claim =
  let open Gpu in
  let format = swapchain_format claim in
  let counts = Multisample.[ Four; Two; Eight ] in
  match
    List.find_opt
      (fun samples -> Multisample.supports_color_format device ~format ~samples)
      counts
  with
  | None ->
      Printf.eprintf "Skipping window multisampling: No supported count\n%!"
  | Some samples ->
      let clear = Color.rgb 0 0 0 in
      let commands f =
        using cancel_command_buffer (acquire_command_buffer device) f
      in
      let target ?depth_format d ~format ~w ~h =
        using Multisample.release_target
          (Multisample.create_target ?depth_format d ~format ~samples ~w ~h)
      in
      let begin_pass ?clear_depth buffer target =
        Multisample.begin_swapchain_render_pass ?clear_depth buffer claim
          ~target ~clear
      in
      let recreate target =
        commands (fun buffer ->
            match begin_pass buffer target with
            | Recreate_target { w; h; format = actual } ->
                check
                  (w > 1 && h > 1 && format = actual)
                  "Window resize reports the image size and color format";
                invalid (fun () -> submit_command_buffer buffer);
                (w, h)
            | No_image ->
                failwith "No window image for the multisample resize test"
            | Pass pass ->
                end_render_pass pass;
                submit_command_buffer buffer;
                failwith "A mismatched multisample target was accepted")
      in
      let w, h = target device ~format ~w:1 ~h:1 recreate in
      let different =
        if format = Rgba8_unorm then Bgra8_unorm else Rgba8_unorm
      in
      if Multisample.supports_color_format device ~format:different ~samples
      then
        target device ~format:different ~w ~h (fun mismatched ->
            check
              (recreate mismatched = (w, h))
              "Format mismatch reports the same size");
      using destroy_device
        (create_device ~driver:(driver device) context (shader_formats device))
        (fun other ->
          if Multisample.supports_color_format other ~format ~samples then
            target other ~format ~w ~h (fun foreign ->
                commands (fun buffer ->
                    invalid (fun () -> begin_pass buffer foreign);
                    using release_fence
                      (submit_and_acquire_fence buffer)
                      wait_fence)));
      let with_pipeline target f =
        if List.mem Spirv (shader_formats device) then
          let@ vertex = using release_shader (depth_vertex device) in
          let@ fragment = using release_shader (depth_fragment device) in
          let@ pipeline =
            using release_graphics_pipeline
              (Multisample.create_graphics_pipeline target ~vertex ~fragment
                 ~primitive:Triangle_list)
          in
          f (Some pipeline)
        else f None
      in
      let draw_frames ?depth_format () =
        let@ target = target ?depth_format device ~format ~w ~h in
        let@ pipeline = with_pipeline target in
        let uniforms = uniform_coordinates 0.25 1. 0. 0. in
        for _ = 1 to 3 do
          commands (fun buffer ->
              invalid (fun () -> begin_pass ~clear_depth:nan buffer target);
              match begin_pass buffer target with
              | No_image -> failwith "No window image for multisample drawing"
              | Recreate_target _ ->
                  failwith "The replacement multisample target should fit"
              | Pass pass ->
                  Fun.protect
                    ~finally:(fun () ->
                      end_render_pass pass;
                      submit_command_buffer buffer)
                    (fun () ->
                      Gc.full_major ();
                      check
                        (render_pass_size pass = (w, h))
                        "Window resolve size";
                      invalid (fun () -> Multisample.release_target target);
                      invalid (fun () -> submit_command_buffer buffer);
                      Option.iter
                        (fun pipeline ->
                          draw_depth buffer pass pipeline uniforms)
                        pipeline;
                      end_render_pass pass;
                      invalid (fun () -> begin_pass buffer target);
                      invalid (fun () -> cancel_command_buffer buffer);
                      invalid (fun () -> release_window claim)))
        done;
        wait_idle device
      in
      draw_frames ();
      (match
         List.find_opt
           (fun format ->
             Multisample.supports_depth_format device ~format ~samples)
           Depth.[ D16_unorm; D24_unorm; D32_float ]
       with
      | Some depth_format -> draw_frames ~depth_format ()
      | None ->
          Printf.eprintf
            "Skipping window multisample depth: No matching format\n%!");
      check
        (clear_and_present claim clear)
        "Claim reusable after multisample submission"

let stencil_format device =
  match
    List.find_opt
      (Gpu.Stencil.supports_format device)
      Gpu.Stencil.[ D24_unorm_s8_uint; D32_float_s8_uint ]
  with
  | Some format -> format
  | None -> failwith "No SDL GPU stencil format is available"

let stencil_rendering device =
  let open Gpu in
  let format = Rgba8_unorm and stencil_format = stencil_format device in
  let black = Color.rgb 0 0 0 and red = Color.rgb 255 0 0 in
  let green = Color.rgb 0 255 0 in
  let w = 4 and h = 2 in
  List.iter
    (fun mask ->
      invalid (fun () -> Stencil.state ~compare_mask:mask (Stencil.face Equal));
      invalid (fun () -> Stencil.state ~write_mask:mask (Stencil.face Always)))
    [ -1; 256 ];
  invalid (fun () ->
      Stencil.create_target device ~format:stencil_format ~w:0 ~h);
  let@ stencil =
    using Stencil.release_target
      (Stencil.create_target device ~format:stencil_format ~w ~h)
  in
  check (Stencil.target_format stencil = stencil_format) "Stencil target format";
  check (Stencil.target_size stencil = (w, h)) "Stencil target size";
  let@ color =
    using release_texture
      (create_texture device ~format ~usage:Color_target ~w ~h)
  in
  let@ vertex = using release_shader (depth_vertex device) in
  let@ fragment = using release_shader (depth_fragment device) in
  let pipeline ?color_write_mask ?depth_test ?depth_write ?stencil () =
    Stencil.create_graphics_pipeline ?color_write_mask ?depth_test ?depth_write
      ?stencil device ~format ~stencil_format ~vertex ~fragment
      ~primitive:Triangle_list
  in
  invalid (fun () -> pipeline ~depth_write:true ());
  let exact = Stencil.state ~write_mask:0 (Stencil.face Equal) in
  let low =
    Stencil.state ~compare_mask:0x0f ~write_mask:0 (Stencil.face Equal)
  in
  let mark =
    Stencil.state ~write_mask:0x0f (Stencil.face ~pass:Replace Always)
  in
  let depth_fail =
    Stencil.state (Stencil.face ~depth_fail:Increment_clamp Always)
  in
  let@ mask =
    using release_graphics_pipeline
      (pipeline ~color_write_mask:[] ~stencil:mark ())
  in
  let@ read = using release_graphics_pipeline (pipeline ~stencil:exact ()) in
  let@ both =
    using release_graphics_pipeline (pipeline ~depth_test:Less ~stencil:low ())
  in
  let@ solid = using release_graphics_pipeline (pipeline ~depth_test:Less ()) in
  let@ increment =
    using release_graphics_pipeline
      (pipeline ~color_write_mask:[] ~depth_test:Less ~stencil:depth_fail ())
  in
  let start ?depth_load ?depth_store ?stencil_load ?stencil_store commands =
    Stencil.begin_render_pass ?depth_load ?depth_store ?stencil_load
      ?stencil_store commands ~target:color ~load:(Clear black) ~stencil
  in
  let run ?depth_load ?depth_store ?stencil_load ?stencil_store draw =
    submit_gpu device (fun commands ->
        let pass =
          start ?depth_load ?depth_store ?stencil_load ?stencil_store commands
        in
        using end_render_pass pass (draw commands);
        invalid (fun () -> Stencil.set_reference pass 0))
  in
  let expect color_value message =
    check (color_target_matches device color color_value ~tolerance:0) message
  in
  let expect_mask message =
    check
      (image_matches device color (fun x _ -> if x < 2 then red else black))
      message
  in
  let near = uniform_coordinates 0.25 1. 0. 0. in
  let far = uniform_coordinates 0.75 0. 0. 1. in
  let overlay = uniform_coordinates 0.75 0. 1. 0. in
  submit_gpu device (fun commands ->
      List.iter
        (fun value ->
          invalid (fun () -> start ~stencil_load:(Clear value) commands))
        [ -1; 256 ];
      with_color_pass commands ~target:color ~load:(Clear black) (fun pass ->
          invalid (fun () -> Stencil.set_reference pass 1);
          invalid (fun () -> bind_graphics_pipeline pass read)));
  run ~stencil_load:(Clear 0xa0) ~stencil_store:Store (fun commands pass ->
      Gc.full_major ();
      invalid (fun () -> Stencil.release_target stencil);
      invalid (fun () -> Stencil.set_reference pass (-1));
      invalid (fun () -> Stencil.set_reference pass 256);
      set_scissor pass (Some (rect 0 0 2 h));
      Stencil.set_reference pass 0xb5;
      draw_depth commands pass mask near);
  expect black "Writing only stencil leaves color unchanged";
  run ~stencil_load:Load ~stencil_store:Store (fun commands pass ->
      Stencil.set_reference pass 0xa5;
      draw_depth commands pass read near);
  expect_mask "Stencil store, load, and masked replacement";
  List.iter
    (fun (first, second) ->
      run ~depth_store:Store ~stencil_load:Load ~stencil_store:Store
        (fun commands pass ->
          Stencil.set_reference pass 0x35;
          draw_depth commands pass both first;
          draw_depth commands pass both second);
      expect_mask "The stencil mask and nearest depth both apply")
    [ (near, far); (far, near) ];
  run ~depth_load:Load ~stencil_load:Load (fun commands pass ->
      Stencil.set_reference pass 5;
      draw_depth commands pass both far);
  expect black "Stored depth and stencil load independently";
  run (fun commands pass ->
      draw_depth commands pass solid near;
      draw_depth commands pass increment far;
      Stencil.set_reference pass 1;
      draw_depth commands pass read overlay);
  expect green "Stencil operation on depth failure";
  let reject = Stencil.state (Stencil.face ~fail:Replace Never) in
  using release_graphics_pipeline (pipeline ~stencil:reject ()) (fun rejected ->
      run (fun commands pass ->
          Stencil.set_reference pass 9;
          draw_depth commands pass rejected far;
          draw_depth commands pass read overlay));
  expect green "Stencil operation on stencil failure";
  run (fun commands pass -> draw_depth commands pass read near);
  expect red "A new pass starts with a zero stencil reference"

let stencil_window device claim =
  let open Gpu in
  let clear = Color.rgb 0 0 0 and format = stencil_format device in
  let with_target ~w ~h =
    using Stencil.release_target (Stencil.create_target device ~format ~w ~h)
  in
  let commands f =
    using cancel_command_buffer (acquire_command_buffer device) f
  in
  let w, h =
    with_target ~w:1 ~h:1 (fun stencil ->
        commands (fun buffer ->
            match
              Stencil.begin_swapchain_render_pass buffer claim ~clear ~stencil
            with
            | Resize_stencil (w, h) ->
                invalid (fun () -> submit_command_buffer buffer);
                check (w > 1 && h > 1) "Window stencil target size";
                (w, h)
            | No_image -> failwith "No image for the stencil window test"
            | Pass pass ->
                end_render_pass pass;
                submit_command_buffer buffer;
                failwith "An undersized stencil target was accepted"))
  in
  let@ stencil = with_target ~w ~h in
  let@ buffer = commands in
  match Stencil.begin_swapchain_render_pass buffer claim ~clear ~stencil with
  | No_image -> failwith "No image for stencil drawing"
  | Resize_stencil _ -> failwith "The replacement stencil target should fit"
  | Pass pass ->
      Fun.protect
        ~finally:(fun () ->
          end_render_pass pass;
          using release_fence (submit_and_acquire_fence buffer) wait_fence)
        (fun () ->
          check (render_pass_size pass = (w, h)) "Stencil pass size";
          Stencil.set_reference pass 7;
          invalid (fun () -> Stencil.release_target stencil);
          if List.mem Spirv (shader_formats device) then
            let@ vertex = using release_shader (depth_vertex device) in
            let@ fragment = using release_shader (depth_fragment device) in
            let@ pipeline =
              using release_graphics_pipeline
                (Stencil.create_swapchain_pipeline claim ~stencil_format:format
                   ~stencil:(Stencil.state (Stencil.face ~pass:Replace Always))
                   ~vertex ~fragment ~primitive:Triangle_list)
            in
            draw_depth buffer pass pipeline (uniform_coordinates 0.25 1. 0. 0.))

let multisample_stencil_formats device format =
  let open Gpu in
  List.find_map
    (fun samples ->
      if not (Multisample.supports_color_format device ~format ~samples) then
        None
      else
        List.find_opt
          (fun format ->
            Stencil.Multisample.supports_format device ~format ~samples)
          Stencil.[ D24_unorm_s8_uint; D32_float_s8_uint ]
        |> Option.map (fun stencil_format -> (samples, stencil_format)))
    Multisample.[ Four; Two; Eight ]

let multisample_stencil_rendering device =
  let open Gpu in
  let module Mask = Stencil.Multisample in
  let format = Rgba8_unorm in
  match multisample_stencil_formats device format with
  | None ->
      Printf.eprintf "Skipping combined stencil MSAA: No matching format\n%!"
  | Some (samples, stencil_format) ->
      let w = 16 and h = 16 in
      let clear = Color.rgb 0 0 0 in
      let@ target =
        using Mask.release_target
          (Mask.create_target device ~format ~stencil_format ~samples ~w ~h)
      in
      check (Mask.target_size target = (w, h)) "Multisample stencil size";
      check
        (Mask.target_format target = stencil_format)
        "Multisample stencil format";
      let@ resolve =
        using release_texture
          (create_texture device ~format ~usage:Color_target ~w ~h)
      in
      let@ mask_vertex = using release_shader (triangle_vertex device) in
      let@ mask_fragment = using release_shader (triangle_fragment device) in
      let mark =
        Stencil.state ~write_mask:0x0f (Stencil.face ~pass:Replace Always)
      in
      let@ writer =
        using release_graphics_pipeline
          (Mask.create_graphics_pipeline target ~color_write_mask:[]
             ~stencil:mark ~vertex:mask_vertex ~fragment:mask_fragment
             ~primitive:Triangle_list)
      in
      let@ vertex = using release_shader (depth_vertex device) in
      let@ fragment = using release_shader (depth_fragment device) in
      let read = Stencil.state ~write_mask:0 (Stencil.face Equal) in
      let@ reader =
        using release_graphics_pipeline
          (Mask.create_graphics_pipeline target ~depth_test:Less ~stencil:read
             ~vertex ~fragment ~primitive:Triangle_list)
      in
      let@ single =
        using release_graphics_pipeline
          (Stencil.create_graphics_pipeline device ~format ~stencil_format
             ~stencil:read ~vertex ~fragment ~primitive:Triangle_list)
      in
      let start ?clear_depth ?clear_stencil commands =
        Mask.begin_render_pass ?clear_depth ?clear_stencil commands ~target
          ~resolve ~clear
      in
      let near = uniform_coordinates 0.25 1. 0. 0. in
      let far = uniform_coordinates 0.75 0. 0. 1. in
      let frame ?clear_depth first second =
        submit_gpu device (fun commands ->
            invalid (fun () -> start ~clear_stencil:(-1) commands);
            invalid (fun () -> start ~clear_stencil:256 commands);
            using end_render_pass
              (start ?clear_depth ~clear_stencil:0xa0 commands) (fun pass ->
                invalid (fun () -> Mask.release_target target);
                invalid (fun () -> release_texture resolve);
                invalid (fun () -> bind_graphics_pipeline pass single);
                bind_graphics_pipeline pass writer;
                Stencil.set_reference pass 0xb5;
                draw_primitives pass ~vertices:3;
                Stencil.set_reference pass 0xa5;
                draw_depth commands pass reader first;
                draw_depth commands pass reader second))
      in
      List.iter
        (fun (first, second) ->
          frame first second;
          let pixels =
            gpu_texture_data device (texture_region resolve) ~size:(4 * w * h)
          in
          let empty = ref false and full = ref false and partial = ref false in
          for i = 0 to (w * h) - 1 do
            let offset = 4 * i in
            let red = pixels.{offset} in
            if red = 0 then empty := true
            else if red = 255 then full := true
            else partial := true;
            check
              (pixels.{offset + 1} = 0
              && pixels.{offset + 2} = 0
              && pixels.{offset + 3} = 255)
              "The far triangle is hidden at every sample"
          done;
          check
            (!empty && !full && !partial)
            "The resolved stencil mask has partial coverage along its edge")
        [ (near, far); (far, near) ];
      frame ~clear_depth:0. near far;
      check
        (color_target_matches device resolve clear ~tolerance:0)
        "Clear depth still controls masked multisample draws";
      Mask.release_target target;
      invalid (fun () -> Mask.target_format target)

let multisample_stencil_window device claim =
  let open Gpu in
  let module Mask = Stencil.Multisample in
  let format = swapchain_format claim in
  match multisample_stencil_formats device format with
  | None ->
      Printf.eprintf "Skipping window stencil MSAA: No matching format\n%!"
  | Some (samples, stencil_format) -> (
      let clear = Color.rgb 0 0 0 in
      let with_target ~w ~h =
        using Mask.release_target
          (Mask.create_target device ~format ~stencil_format ~samples ~w ~h)
      in
      let commands f =
        using cancel_command_buffer (acquire_command_buffer device) f
      in
      let begin_pass ?clear_stencil commands target =
        Mask.begin_swapchain_render_pass ?clear_stencil commands claim ~target
          ~clear
      in
      let w, h =
        with_target ~w:1 ~h:1 (fun target ->
            commands (fun buffer ->
                match begin_pass buffer target with
                | Recreate_target { w; h; format = actual } ->
                    check
                      (w > 1 && h > 1 && actual = format)
                      "Stencil resolve size and format";
                    invalid (fun () -> submit_command_buffer buffer);
                    (w, h)
                | No_image -> failwith "No image for multisample stencil resize"
                | Pass pass ->
                    end_render_pass pass;
                    submit_command_buffer buffer;
                    failwith
                      "An undersized multisample stencil target was accepted"))
      in
      let@ target = with_target ~w ~h in
      let@ buffer = commands in
      invalid (fun () -> begin_pass ~clear_stencil:256 buffer target);
      match begin_pass ~clear_stencil:7 buffer target with
      | No_image -> failwith "No image for window stencil resolve"
      | Recreate_target _ ->
          failwith "The replacement stencil target should fit"
      | Pass pass ->
          Fun.protect
            ~finally:(fun () ->
              end_render_pass pass;
              using release_fence (submit_and_acquire_fence buffer) wait_fence)
            (fun () ->
              Stencil.set_reference pass 7;
              check
                (render_pass_size pass = (w, h))
                "Window multisample stencil size";
              if List.mem Spirv (shader_formats device) then
                let@ vertex = using release_shader (depth_vertex device) in
                let@ fragment = using release_shader (depth_fragment device) in
                let@ pipeline =
                  using release_graphics_pipeline
                    (Mask.create_graphics_pipeline target ~depth_test:Less
                       ~stencil:(Stencil.state (Stencil.face Equal))
                       ~vertex ~fragment ~primitive:Triangle_list)
                in
                draw_depth buffer pass pipeline
                  (uniform_coordinates 0.25 1. 0. 0.)))

let color_target_clears device =
  let open Gpu in
  let with_texture f =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:2 ~h:2)
      f
  in
  let@ a = with_texture in
  let@ b = with_texture in
  let@ c = with_texture in
  let@ d = with_texture in
  let a_color = Color.rgb 15 23 39 in
  let colors =
    [
      (a, a_color);
      (b, Color.rgb 72 8 23);
      (c, Color.rgb 51 75 93);
      (d, Color.rgb 32 64 96);
    ]
  in
  let targets =
    List.map (fun (tex, c) -> Color_targets.target tex ~load:(Clear c)) colors
  in
  submit_gpu device (fun commands ->
      let start targets = Color_targets.begin_render_pass commands ~targets in
      invalid (fun () -> start []);
      invalid (fun () -> start (List.hd targets :: targets));
      invalid (fun () -> start [ List.hd targets; List.hd targets ]);
      using end_render_pass (start targets) (fun pass ->
          Gc.full_major ();
          check (render_pass_size pass = (2, 2)) "Four color target size";
          List.iter
            (fun (tex, _) -> invalid (fun () -> release_texture tex))
            colors));
  List.iter
    (fun (tex, c) ->
      check
        (color_target_matches device tex c ~tolerance:0)
        "Independent color clear")
    colors;
  let replacement = Color.rgb 41 57 89 in
  submit_gpu device (fun commands ->
      let targets =
        Color_targets.
          [
            target a ~load:Load; target ~cycle:true b ~load:(Clear replacement);
          ]
      in
      using end_render_pass (Color_targets.begin_render_pass commands ~targets)
        (fun _ -> ()));
  check
    (color_target_matches device a a_color ~tolerance:0)
    "Keep the first color target";
  check
    (color_target_matches device b replacement ~tolerance:0)
    "Cycle and clear the second color target"

let color_target_rendering device =
  let open Gpu in
  let module Targets = Color_targets in
  let black = Color.rgb 0 0 0 and red = Color.rgb 255 0 0 in
  let blue = Color.rgb 0 0 255 in
  let@ a =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Sampled_color_target
         ~w:2 ~h:2)
  in
  let@ b =
    using release_texture
      (create_texture device ~format:Bgra8_unorm ~usage:Sampled_color_target
         ~mip_levels:2 ~w:4 ~h:4)
  in
  let outputs = Targets.[ output Rgba8_unorm; output Bgra8_unorm ] in
  let run ?depth ?(color = black) record =
    submit_gpu device (fun commands ->
        let targets =
          Targets.
            [
              target a ~load:(Clear black);
              target ~mip_level:1 b ~load:(Clear color);
            ]
        in
        using end_render_pass
          (Targets.begin_render_pass ?depth commands ~targets)
          (record commands))
  in
  let both_targets ?(tolerance = 0) ca cb message =
    check (color_target_matches device a ca ~tolerance) message;
    check
      (image_matches device ~mip_level:1 ~tolerance b (fun _ _ -> cb))
      message
  in
  let@ vertex = using release_shader (depth_vertex device) in
  let@ fragment =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv
         (shader_code "outputs.frag.spv"))
  in
  let pipeline ?depth outputs =
    Targets.create_graphics_pipeline ?depth device ~outputs ~vertex ~fragment
      ~primitive:Triangle_list
  in
  invalid (fun () -> pipeline []);
  invalid (fun () ->
      pipeline (List.init 5 (fun _ -> Targets.output Rgba8_unorm)));
  let@ reversed =
    using release_graphics_pipeline (pipeline (List.rev outputs))
  in
  let@ single_fragment = using release_shader (depth_fragment device) in
  let@ single =
    using release_graphics_pipeline
      (create_graphics_pipeline device ~format:Rgba8_unorm ~vertex
         ~fragment:single_fragment ~primitive:Triangle_list)
  in
  let@ blend =
    using release_graphics_pipeline
      (pipeline
         Targets.
           [
             output Rgba8_unorm;
             output ~blend:Blend.additive ~color_write_mask:[ Blue ] Bgra8_unorm;
           ])
  in
  submit_gpu device (fun commands ->
      invalid (fun () ->
          Targets.begin_render_pass commands
            ~targets:
              Targets.
                [ target a ~load:(Clear black); target b ~load:(Clear black) ]);
      invalid (fun () ->
          Targets.begin_render_pass commands
            ~targets:
              Targets.
                [
                  target a ~load:(Clear black);
                  target ~mip_level:1 ~cycle:true b ~load:Dont_care;
                ]));
  run ~color:(Color.rgb 17 23 64) (fun commands pass ->
      check
        (render_pass_size pass = (2, 2))
        "Color targets use the selected mip size";
      invalid (fun () -> bind_graphics_pipeline pass reversed);
      invalid (fun () -> bind_graphics_pipeline pass single);
      draw_depth commands pass blend (uniform_coordinates 0.25 0.5 0. 0.));
  both_targets ~tolerance:1 (Color.rgb 128 0 0) (Color.rgb 17 23 192)
    "Outputs have independent formats, blending, and write masks";
  let@ sample_vertex =
    using release_shader
      (create_shader device ~stage:Vertex ~format:Spirv ~samplers:1
         ~uniform_buffers:1
         (shader_code "resources.vert.spv"))
  in
  let@ sample_fragment =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv ~samplers:2
         ~uniform_buffers:1
         (shader_code "resources.frag.spv"))
  in
  let@ sampler =
    using release_sampler (create_sampler device ~filter:Nearest)
  in
  let@ sampling =
    using release_graphics_pipeline
      (Targets.create_graphics_pipeline device ~outputs ~vertex:sample_vertex
         ~fragment:sample_fragment ~primitive:Triangle_list)
  in
  run (fun _ pass ->
      bind_graphics_pipeline pass sampling;
      List.iter
        (fun texture ->
          invalid (fun () ->
              bind_samplers pass ~stage:Vertex [| (texture, sampler) |]))
        [ a; b ]);
  let depth_format = Depth.D16_unorm in
  let@ depth =
    using Depth.release_target
      (Depth.create_target device ~format:depth_format ~w:2 ~h:2)
  in
  let@ solid =
    using release_graphics_pipeline
      (pipeline ~depth:(Targets.depth_state depth_format) outputs)
  in
  let near = uniform_coordinates 0.25 1. 0. 0. in
  let far = uniform_coordinates 0.75 0. 0. 1. in
  List.iter
    (fun (first, second) ->
      run ~depth:(Targets.depth_target depth) (fun commands pass ->
          invalid (fun () -> Depth.release_target depth);
          invalid (fun () -> bind_graphics_pipeline pass blend);
          draw_depth commands pass solid first;
          draw_depth commands pass solid second);
      both_targets red blue "Depth ordering applies to both outputs")
    [ (near, far); (far, near) ];
  let format = stencil_format device in
  let@ stencil =
    using Stencil.release_target
      (Stencil.create_target device ~format ~w:2 ~h:2)
  in
  let test = Stencil.state ~write_mask:0 (Stencil.face Equal) in
  let@ masked =
    using release_graphics_pipeline
      (pipeline ~depth:(Targets.stencil_state ~stencil:test format) outputs)
  in
  run ~depth:(Targets.stencil_target ~stencil_load:(Clear 7) stencil)
    (fun commands pass ->
      Stencil.set_reference pass 7;
      draw_depth commands pass masked near;
      Stencil.set_reference pass 3;
      draw_depth commands pass masked far);
  both_targets red blue "The stencil test masks both outputs";
  submit_gpu device (fun commands ->
      using end_render_pass
        (Targets.begin_render_pass commands
           ~targets:[ Targets.target a ~load:(Clear black) ])
        (fun pass -> draw_depth commands pass single near));
  check
    (color_target_matches device a red ~tolerance:0)
    "A one-target pass accepts the original single-target pipeline"

let upload_resource_textures device commands a b index =
  let open Gpu in
  let pixels reds =
    let bytes = Bytes.make 16 '\255' in
    List.iteri (fun i red -> Bytes.set_uint8 bytes (4 * i) red) reds;
    bytes
  in
  (* Four offset bytes and two eight-byte rows with no padding. *)
  using release_upload_buffer (create_upload_buffer device ~size:20) (fun src ->
      let ended =
        with_copy_pass commands (fun pass ->
            invalid (fun () -> upload_to_texture pass ~src ~dst:a);
            let first = pixels [ 0; 255; 255; 0 ] in
            write_upload_buffer src
              (packed_bytes (Bytes.cat (Bytes.create 4) first));
            invalid (fun () -> upload_to_texture ~src_offset:2 pass ~src ~dst:a);
            invalid (fun () -> upload_to_texture ~src_offset:8 pass ~src ~dst:a);
            upload_to_texture ~src_offset:4 pass ~src ~dst:a;
            write_upload_buffer src (packed_bytes (pixels [ 255; 0; 0; 255 ]));
            upload_to_texture ~cycle:true pass ~src ~dst:b;
            let indices = Bytes.make 8 '\000' in
            Bytes.set_uint16_ne indices 2 1;
            Bytes.set_uint16_ne indices 4 2;
            write_upload_buffer src (packed_bytes indices);
            upload_to_buffer pass ~src ~dst:index ~size:8;
            pass)
      in
      invalid (fun () -> upload_to_texture ended ~src ~dst:a))

let resource_draws device claim pipeline a b nearest linear =
  let open Gpu in
  let with_target f =
    using release_texture (create_color_target device claim) f
  in
  let with_pass commands target f =
    with_color_pass commands ~target ~load:(Clear (Color.rgba 0 0 0 0)) f
  in
  let vertex = uniform_coordinates 0.75 0.25 0. 0. in
  let initial = uniform_coordinates 0.25 0.25 0.25 0.25 in
  let updated = uniform_coordinates 0.75 0.25 0.75 0.25 in
  let va = [| (a, nearest) |] and fb = [| (a, nearest); (b, linear) |] in
  using release_buffer (create_index_buffer device ~format:Uint16 ~size:8)
    (fun index ->
      with_target (fun first ->
          with_target (fun second ->
              using cancel_command_buffer (acquire_command_buffer device)
                (fun commands ->
                  upload_resource_textures device commands a b index;
                  let push stage slot data =
                    push_uniform_data commands ~stage ~slot data
                  in
                  invalid (fun () -> push Vertex (-1) vertex);
                  invalid (fun () -> push Fragment 4 initial);
                  List.iter
                    (fun size ->
                      invalid (fun () ->
                          push Vertex 0 (packed_bytes (Bytes.create size))))
                    [ 0; 3; 4100 ];
                  push Vertex 3 (packed_bytes (Bytes.make 4096 '\000'));
                  push Vertex 0 vertex;
                  with_pass commands first (fun pass ->
                      let draw () = draw_indexed_primitives pass ~indices:3 in
                      invalid (fun () -> bind_samplers pass ~stage:Vertex va);
                      bind_graphics_pipeline pass pipeline;
                      bind_index_buffer pass index;
                      invalid (fun () ->
                          bind_samplers ~first_slot:(-1) pass ~stage:Vertex va);
                      invalid (fun () ->
                          bind_samplers ~first_slot:1 pass ~stage:Vertex va);
                      invalid (fun () ->
                          bind_samplers ~first_slot:1 pass ~stage:Fragment fb);
                      bind_samplers ~first_slot:2 pass ~stage:Fragment [||];
                      bind_samplers pass ~stage:Vertex va;
                      bind_samplers pass ~stage:Fragment fb;
                      invalid draw;
                      push Fragment 0 initial;
                      Bigarray.Array1.blit updated initial;
                      bind_graphics_pipeline pass pipeline;
                      bind_samplers pass ~stage:Vertex va;
                      bind_samplers ~first_slot:1 pass ~stage:Fragment
                        [| fb.(1) |];
                      invalid draw;
                      bind_samplers pass ~stage:Fragment [| fb.(0) |];
                      Gc.full_major ();
                      draw ());
                  with_pass commands second (fun pass ->
                      bind_graphics_pipeline pass pipeline;
                      invalid (fun () ->
                          bind_samplers pass ~stage:Vertex
                            [| (first, nearest) |]);
                      bind_samplers pass ~stage:Vertex va;
                      bind_samplers pass ~stage:Fragment fb;
                      push Fragment 0 initial;
                      draw_primitives pass ~vertices:3;
                      release_sampler linear;
                      invalid (fun () -> bind_samplers pass ~stage:Fragment fb);
                      fb.(1) <- (b, nearest);
                      invalid (fun () -> draw_primitives pass ~vertices:3);
                      release_texture a;
                      invalid (fun () -> bind_samplers pass ~stage:Vertex va));
                  using release_fence
                    (submit_and_acquire_fence commands)
                    wait_fence;
                  invalid (fun () -> push Vertex 0 vertex));
              check
                (color_target_matches device first (Color.rgb 255 0 255)
                   ~tolerance:0)
                "GPU shader resources in the first draw";
              check
                (color_target_matches device second (Color.rgb 255 255 0)
                   ~tolerance:0)
                "GPU shader resources after a uniform update")))

let shader_resources device context claim =
  let open Gpu in
  let texture () = create_sampled_texture device ~w:2 ~h:2 in
  using release_graphics_pipeline
    (resource_pipeline device ~format:(swapchain_format claim))
    (fun pipeline ->
      using release_texture (texture ()) (fun a ->
          using release_texture (texture ()) (fun b ->
              using release_sampler (create_sampler device ~filter:Nearest)
                (fun nearest ->
                  using release_sampler (create_sampler device ~filter:Linear)
                    (fun linear ->
                      wrong_sampler_device device context claim pipeline a
                        nearest;
                      resource_draws device claim pipeline a b nearest linear)))))

let texture_upload_formats device =
  let open Gpu in
  check
    (supports_texture_format device ~format:Rgba8_unorm
       ~usage:Sampled_color_target)
    "RGBA8 can be sampled and rendered to";
  let test format bytes alignment =
    if supports_texture_format device ~format ~usage:Sampled then
      using release_texture
        (create_texture device ~format ~usage:Sampled ~w:1 ~h:1) (fun target ->
          check (texture_format target = format) "GPU texture format";
          check (texture_mip_levels target = 1) "Default mip level count";
          let region = texture_region target in
          let padded = String.make alignment '\000' ^ bytes in
          let size = (String.length padded + 3) land lnot 3 in
          submit_gpu device (fun commands ->
              invalid (fun () ->
                  begin_render_pass commands ~target ~load:Dont_care);
              using release_upload_buffer (create_upload_buffer device ~size)
                (fun src ->
                  write_upload_buffer src
                    (packed_bytes (Bytes.of_string padded));
                  with_copy_pass commands (fun pass ->
                      invalid (fun () ->
                          upload_to_texture ~src_offset:(alignment / 2) pass
                            ~src ~dst:target);
                      upload_to_texture ~src_offset:alignment pass ~src
                        ~dst:target)));
          check
            (gpu_texture_matches device region bytes ~tolerance:0)
            "Packed mip upload bytes";
          release_texture target;
          invalid (fun () -> texture_size target))
  in
  test R8_unorm "\213" 4;
  let half = Bytes.create 8 in
  List.iteri
    (fun i n -> Bytes.set_uint16_ne half (2 * i) n)
    [ 0x3c00; 0x3800; 0x3400; 0x3c00 ];
  test Rgba16_float (Bytes.to_string half) 8;
  let packed = Bytes.create 4 in
  Bytes.set_int32_ne packed 0 0xc8040200l;
  test Rgb10a2_unorm (Bytes.to_string packed) 4

let partial_texture_uploads device =
  let open Gpu in
  let@ atlas =
    using release_texture
      (create_texture ~mip_levels:2 device ~format:Rgba8_unorm ~usage:Sampled
         ~w:8 ~h:6)
  in
  let@ single =
    using release_texture (create_sampled_texture device ~w:2 ~h:2)
  in
  let@ src =
    using release_upload_buffer (create_upload_buffer device ~size:1024)
  in
  let background = "\010\020\030\255" in
  let red = "\210\011\031\255"
  and green = "\019\222\032\255"
  and blue = "\012\015\248\255" in
  let pixels color count =
    String.concat "" (List.init count (fun _ -> color))
  in
  let write bytes = write_upload_buffer src (packed_bytes bytes) in
  let tile ~offset ~pitch rows =
    let size =
      offset + ((List.length rows - 1) * pitch) + String.length (List.hd rows)
    in
    let packed = Bytes.make size '\127' in
    List.iteri
      (fun y row ->
        Bytes.blit_string row 0 packed
          (offset + (y * pitch))
          (String.length row))
      rows;
    packed
  in
  let base = rect 2 1 2 3 in
  let mip = rect 1 1 3 2 in
  submit_gpu device (fun commands ->
      let ended =
        with_copy_pass commands (fun pass ->
            write (Bytes.of_string (pixels background 48));
            upload_to_texture pass ~src ~dst:atlas;
            upload_to_texture ~mip_level:1 pass ~src ~dst:atlas;
            invalid (fun () ->
                upload_to_texture ~cycle:true pass ~src ~dst:atlas);
            invalid (fun () ->
                upload_to_texture ~cycle:true ~rect:(rect 0 0 1 2) pass ~src
                  ~dst:single);
            upload_to_texture ~cycle:true ~rect:(rect 0 0 2 2) pass ~src
              ~dst:single;
            List.iter
              (fun rect ->
                invalid (fun () -> upload_to_texture ~rect pass ~src ~dst:atlas))
              [
                rect 0 0 0 1;
                rect 0 0 1 (-1);
                rect (-1) 0 2 1;
                rect 0 (-1) 1 2;
                rect 7 0 2 2;
                rect 0 5 2 2;
                rect max_int 0 1 1;
              ];
            invalid (fun () ->
                upload_to_texture ~mip_level:1 ~rect:base pass ~src ~dst:atlas);
            invalid (fun () ->
                upload_to_texture ~mip_level:2 ~rect:mip pass ~src ~dst:atlas);
            List.iter
              (fun pitch ->
                invalid (fun () ->
                    upload_to_texture ~pitch ~rect:base pass ~src ~dst:atlas))
              [ -4; 0; 4; 10; max_int ];
            if Sys.int_size > 32 then
              invalid (fun () ->
                  upload_to_texture
                    ~pitch:(Int64.to_int 0x8000_0000L)
                    ~rect:base pass ~src ~dst:atlas);
            invalid (fun () ->
                upload_to_texture ~src_offset:2 ~rect:base pass ~src ~dst:atlas);
            let padded =
              tile ~offset:4 ~pitch:16
                [ pixels red 2; pixels green 2; pixels blue 2 ]
            in
            write (Bytes.sub padded 0 (Bytes.length padded - 1));
            invalid (fun () ->
                upload_to_texture ~src_offset:4 ~pitch:16 ~rect:base pass ~src
                  ~dst:atlas);
            write padded;
            Domain.join
              (Domain.spawn (fun () ->
                   invalid (fun () ->
                       upload_to_texture ~rect:base pass ~src ~dst:atlas)));
            upload_to_texture ~src_offset:4 ~pitch:16 ~rect:base pass ~src
              ~dst:atlas;
            write (tile ~offset:12 ~pitch:300 [ pixels blue 3; pixels red 3 ]);
            upload_to_texture ~mip_level:1 ~src_offset:12 ~pitch:300 ~rect:mip
              pass ~src ~dst:atlas;
            write (Bytes.of_string (pixels blue 2));
            upload_to_texture ~rect:(rect 0 4 2 1) pass ~src ~dst:atlas;
            write (Bytes.of_string ("skip" ^ green));
            upload_to_texture ~src_offset:4 ~pitch:512 ~rect:(rect 7 5 1 1) pass
              ~src ~dst:atlas;
            let aligned =
              tile ~offset:512 ~pitch:256 [ pixels green 2; pixels red 2 ]
            in
            write (Bytes.extend aligned 0 (1024 - Bytes.length aligned));
            upload_to_texture ~src_offset:512 ~pitch:256 ~cycle:true pass ~src
              ~dst:single;
            pass)
      in
      invalid (fun () -> upload_to_texture ~rect:base ended ~src ~dst:atlas);
      release_upload_buffer src;
      with_copy_pass commands (fun pass ->
          invalid (fun () -> upload_to_texture ~rect:base pass ~src ~dst:atlas)));
  let color bytes =
    Color.rgb (Char.code bytes.[0]) (Char.code bytes.[1]) (Char.code bytes.[2])
  in
  let bg = color background
  and red = color red
  and green = color green
  and blue = color blue in
  let base_pixels x y =
    match (x, y) with
    | (2 | 3), 1 -> red
    | (2 | 3), 2 -> green
    | (2 | 3), 3 | (0 | 1), 4 -> blue
    | 7, 5 -> green
    | _ -> bg
  in
  check
    (image_matches device atlas base_pixels)
    "Packed and padded updates leave other atlas pixels unchanged";
  check
    (image_matches device ~mip_level:1 atlas (fun x y ->
         if x = 0 || y = 0 then bg else if y = 1 then blue else red))
    "Upload to the edge of a smaller mip level with a wide pitch";
  check
    (image_matches device single (fun _ y -> if y = 0 then green else red))
    "Aligned pitched upload replaces a whole cycling texture";
  release_texture single;
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      let@ discarded =
        using release_upload_buffer (create_upload_buffer device ~size:4)
      in
      write_upload_buffer discarded
        (packed_bytes (Bytes.of_string "\090\091\092\255"));
      with_copy_pass commands (fun pass ->
          let rect = rect 2 1 1 1 in
          invalid (fun () ->
              upload_to_texture ~rect pass ~src:discarded ~dst:single);
          upload_to_texture ~rect pass ~src:discarded ~dst:atlas));
  check (image_matches device atlas base_pixels) "Cancel a partial atlas update"

let partial_r8_uploads device =
  let open Gpu in
  if supports_texture_format device ~format:R8_unorm ~usage:Sampled then (
    let@ texture =
      using release_texture
        (create_texture device ~format:R8_unorm ~usage:Sampled ~w:4 ~h:3)
    in
    let@ src =
      using release_upload_buffer (create_upload_buffer device ~size:16)
    in
    submit_gpu device (fun commands ->
        with_copy_pass commands (fun pass ->
            write_upload_buffer src (packed_bytes (Bytes.make 12 '\000'));
            upload_to_texture pass ~src ~dst:texture;
            write_upload_buffer src
              (packed_bytes (Bytes.of_string "skip\001\002pad\003\004"));
            upload_to_texture ~src_offset:4 ~pitch:5 ~rect:(rect 1 1 2 2) pass
              ~src ~dst:texture));
    check
      (gpu_texture_matches device (texture_region texture)
         "\000\000\000\000\000\001\002\000\000\003\004\000" ~tolerance:0)
      "Single-byte pixels support a pitch that is not a multiple of four")

let texture_downloads device =
  let open Gpu in
  let@ texture =
    using release_texture
      (create_texture ~mip_levels:2 device ~format:Rgba8_unorm
         ~usage:Sampled_color_target ~w:8 ~h:8)
  in
  let@ dst =
    using release_download_buffer (create_download_buffer device ~size:44)
  in
  let@ too_small =
    using release_download_buffer (create_download_buffer device ~size:40)
  in
  let@ aligned =
    using release_download_buffer (create_download_buffer device ~size:1024)
  in
  let@ discarded =
    using release_download_buffer (create_download_buffer device ~size:16)
  in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  let source_bytes = Bytes.init 64 (fun i -> Char.chr ((i * 3) + 1)) in
  let crop = texture_region ~mip_level:1 ~rect:(rect 1 1 2 2) texture in
  let cleared = texture_region ~rect:(rect 3 2 1 2) texture in
  with_color_pass commands ~target:texture
    ~load:(Clear (Color.rgb 17 34 51))
    ignore;
  with_copy_pass commands (fun pass ->
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:64)
      in
      write_upload_buffer upload (packed_bytes source_bytes);
      upload_to_texture ~mip_level:1 pass ~src:upload ~dst:texture;
      invalid (fun () ->
          download_from_texture pass ~src:{ crop with mip_level = 2 } ~dst);
      invalid (fun () ->
          download_from_texture pass ~src:{ crop with rect = rect 3 1 2 2 } ~dst);
      invalid (fun () ->
          download_from_texture pass ~src:{ crop with rect = rect 0 0 0 1 } ~dst);
      invalid (fun () -> download_from_texture ~pitch:4 pass ~src:crop ~dst);
      invalid (fun () -> download_from_texture ~pitch:10 pass ~src:crop ~dst);
      invalid (fun () ->
          download_from_texture ~pitch:max_int pass ~src:crop ~dst);
      invalid (fun () ->
          download_from_texture ~dst_offset:2 pass ~src:crop ~dst);
      invalid (fun () ->
          download_from_texture ~dst_offset:12 ~pitch:16 pass ~src:crop
            ~dst:too_small);
      download_from_texture ~dst_offset:12 ~pitch:16 pass ~src:crop ~dst;
      download_from_texture ~dst_offset:512 ~pitch:256 pass ~src:cleared
        ~dst:aligned;
      download_from_texture pass ~src:crop ~dst:discarded;
      release_download_buffer discarded;
      invalid (fun () -> download_from_texture pass ~src:crop ~dst:discarded));
  release_texture texture;
  let@ fence = using release_fence (submit_and_acquire_fence commands) in
  release_fence fence;
  let packed = byte_buffer 16 in
  invalid (fun () -> read_download_buffer dst packed);
  wait_idle device;
  let actual = byte_buffer 8 in
  read_download_buffer aligned actual;
  check
    (bytes_match actual "\017\034\051\255\017\034\051\255")
    "Aligned download after rendering in the same command buffer";
  let row1 = Bytes.sub_string source_bytes 20 8
  and row2 = Bytes.sub_string source_bytes 36 8 in
  read_download_buffer dst packed;
  check
    (bytes_match packed (row1 ^ row2))
    "Tight bigarray from a padded mip download";
  let padded = packed_bytes (Bytes.make 24 '!') in
  let slice = Bigarray.Array1.sub padded 2 20 in
  invalid (fun () -> read_download_buffer ~dst_offset:2 ~pitch:11 dst slice);
  invalid (fun () -> read_download_buffer ~pitch:max_int dst slice);
  read_download_buffer ~dst_offset:1 ~pitch:11 dst slice;
  check
    (bytes_match padded ("!!!" ^ row1 ^ "!!!" ^ row2 ^ "!!"))
    "Mip download preserves padding and bytes outside the slice";
  let@ next = using cancel_command_buffer (acquire_command_buffer device) in
  with_copy_pass next (fun pass ->
      invalid (fun () -> download_from_texture pass ~src:crop ~dst))

let texture_mipmaps device =
  let open Gpu in
  let make ~mip_levels usage w h =
    using release_texture
      (create_texture ~mip_levels device ~format:Rgba8_unorm ~usage ~w ~h)
  in
  let@ texture = make ~mip_levels:3 Sampled_color_target 8 4 in
  let@ single = make ~mip_levels:1 Sampled_color_target 2 2 in
  let@ sampled = make ~mip_levels:2 Sampled 2 2 in
  let@ target_only = make ~mip_levels:2 Color_target 2 2 in
  let@ thin = make ~mip_levels:3 Sampled_color_target 4 1 in
  let@ dead = make ~mip_levels:2 Sampled_color_target 2 2 in
  release_texture dead;
  let original x y =
    Color.rgb
      (8 + (32 * (x / 2)) + (16 * (x mod 2)))
      (16 + (64 * (y / 2)) + (32 * (y mod 2)))
      (8 + (80 * ((x + y) mod 2)))
  in
  let solid = Color.rgb 20 100 200 in
  let@ spare = using cancel_command_buffer (acquire_command_buffer device) in
  submit_gpu device (fun commands ->
      List.iter
        (fun tex -> invalid (fun () -> generate_mipmaps commands tex))
        [ single; sampled; target_only; dead ];
      if driver device <> "metal" then
        invalid (fun () -> generate_mipmaps commands thin)
      else (
        with_color_pass commands ~target:thin ~load:(Clear solid) ignore;
        generate_mipmaps commands thin);
      Domain.join
        (Domain.spawn (fun () ->
             invalid (fun () -> generate_mipmaps commands texture)));
      with_color_pass commands ~target:texture ~load:(Clear solid) (fun _ ->
          invalid (fun () -> generate_mipmaps commands texture);
          invalid (fun () -> generate_mipmaps spare texture));
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:128)
      in
      write_upload_buffer upload (packed_bytes (image_bytes ~w:8 ~h:4 original));
      with_copy_pass commands (fun pass ->
          invalid (fun () -> generate_mipmaps commands texture);
          upload_to_texture pass ~src:upload ~dst:texture);
      generate_mipmaps commands texture);
  check
    (image_matches device texture original)
    "Mipmap generation preserves level zero";
  let mip1 x y = Color.rgb (16 + (32 * x)) (32 + (64 * y)) 48 in
  let mip2 x _ = Color.rgb (32 + (64 * x)) 64 48 in
  check
    (image_matches device ~mip_level:1 ~tolerance:1 texture mip1)
    "First mip filters each block";
  check
    (image_matches device ~mip_level:2 ~tolerance:1 texture mip2)
    "Second mip uses the first";
  if driver device = "metal" then
    check
      (image_matches device ~mip_level:2 ~tolerance:1 thin (fun _ _ -> solid))
      "Generate the smallest mip of a thin texture";

  let replacement = Color.rgb 80 96 48 in
  submit_gpu device (fun commands ->
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:16)
      in
      write_upload_buffer upload
        (packed_bytes (image_bytes ~w:2 ~h:2 (fun _ _ -> replacement)));
      with_copy_pass commands (fun pass ->
          upload_to_texture ~rect:(rect 0 0 2 2) pass ~src:upload ~dst:texture));
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      generate_mipmaps commands texture);
  check
    (image_matches device ~mip_level:1 ~tolerance:1 texture mip1)
    "Canceling generation preserves earlier mip levels";
  submit_gpu device (fun commands -> generate_mipmaps commands texture);
  check
    (image_matches device ~mip_level:1 ~tolerance:1 texture (fun x y ->
         if x = 0 && y = 0 then replacement else mip1 x y))
    "Regenerate after a partial upload";
  check
    (image_matches device ~mip_level:2 ~tolerance:1 texture (fun x y ->
         if x = 0 then Color.rgb 48 80 48 else mip2 x y))
    "Regenerate through the end of the chain";
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:texture ~load:(Clear solid) ignore;
      generate_mipmaps commands texture);
  check
    (image_matches device ~mip_level:2 ~tolerance:1 texture (fun _ _ -> solid))
    "Generate mipmaps from a stored render target";
  cancel_command_buffer spare;
  invalid (fun () -> generate_mipmaps spare texture)

let srgb_mipmaps device =
  let open Gpu in
  let format = Rgba8_srgb and usage = Sampled_color_target in
  if supports_texture_format device ~format ~usage then (
    let@ texture =
      using release_texture
        (create_texture ~mip_levels:2 device ~format ~usage ~w:2 ~h:2)
    in
    let pattern x _ =
      if x = 0 then Color.rgb 0 0 0 else Color.rgb 255 255 255
    in
    submit_gpu device (fun commands ->
        let@ upload =
          using release_upload_buffer (create_upload_buffer device ~size:16)
        in
        write_upload_buffer upload
          (packed_bytes (image_bytes ~w:2 ~h:2 pattern));
        with_copy_pass commands (fun pass ->
            upload_to_texture pass ~src:upload ~dst:texture);
        generate_mipmaps commands texture);
    check
      (image_matches device ~mip_level:1 ~tolerance:1 texture (fun _ _ ->
           Color.rgb 188 188 188))
      "sRGB mip generation filters RGB in linear space")

let texture_copies device =
  let open Gpu in
  let make ?mip_levels ~w ~h format usage =
    create_texture ?mip_levels device ~format ~usage ~w ~h
  in
  let red = Color.rgb 255 0 0
  and green = Color.rgb 0 255 0
  and blue = Color.rgb 0 0 255
  and bg = Color.rgb 10 20 30 in
  let pixels =
    Bytes.of_string "\255\000\000\255\000\255\000\255\000\000\255\255"
  in
  invalid (fun () -> make ~mip_levels:0 ~w:4 ~h:2 Rgba8_unorm Sampled);
  invalid (fun () -> make ~mip_levels:4 ~w:4 ~h:2 Rgba8_unorm Sampled);
  let@ source =
    using release_texture
      (make ~mip_levels:3 ~w:4 ~h:2 Rgba8_unorm Sampled_color_target)
  in
  let@ copied =
    using release_texture (make ~w:3 ~h:2 Rgba8_unorm Color_target)
  in
  let@ scaled =
    using release_texture (make ~w:6 ~h:4 Bgra8_unorm Color_target)
  in
  check (texture_mip_levels source = 3) "Configurable GPU mip levels";
  check (texture_size ~mip_level:1 source = (2, 1)) "GPU first mip size";
  check (texture_size ~mip_level:2 source = (1, 1)) "GPU mip size clamps to one";
  invalid (fun () -> texture_size ~mip_level:(-1) source);
  let mip = texture_region ~mip_level:1 source in
  let thin = texture_region ~mip_level:2 source in
  let crop texture x y w h = texture_region ~rect:(rect x y w h) texture in
  let dest = crop copied 1 0 2 1 and enlarged = crop scaled 1 1 4 2 in
  let dst = texture_region scaled and whole_copy = texture_region copied in
  submit_gpu device (fun commands ->
      invalid (fun () ->
          begin_render_pass ~mip_level:2 commands ~target:source ~load:Dont_care);
      invalid (fun () -> blit_texture commands ~src:thin ~dst ~load:Dont_care);
      invalid (fun () ->
          blit_texture commands ~src:whole_copy ~dst ~load:Dont_care);
      invalid (fun () ->
          blit_texture commands ~src:mip ~dst:(texture_region source)
            ~load:Dont_care);
      invalid (fun () ->
          blit_texture ~cycle:true commands ~src:mip ~dst ~load:(Clear bg));
      using release_upload_buffer (create_upload_buffer device ~size:12)
        (fun src ->
          write_upload_buffer src (packed_bytes pixels);
          with_copy_pass commands (fun pass ->
              invalid (fun () ->
                  blit_texture commands ~src:mip ~dst ~load:Dont_care);
              invalid (fun () -> upload_to_texture pass ~src ~dst:source);
              invalid (fun () ->
                  upload_to_texture ~cycle:true ~mip_level:1 pass ~src
                    ~dst:source);
              upload_to_texture ~mip_level:1 pass ~src ~dst:source;
              upload_to_texture ~mip_level:2 ~src_offset:8 pass ~src ~dst:source));
      with_color_pass commands ~target:copied ~load:(Clear bg) ignore;
      with_copy_pass commands (fun pass ->
          invalid (fun () ->
              copy_texture pass ~src:mip ~dst:(crop scaled 0 0 2 1));
          invalid (fun () -> copy_texture pass ~src:mip ~dst:whole_copy);
          invalid (fun () ->
              copy_texture pass ~src:mip ~dst:(crop copied max_int 0 2 1));
          invalid (fun () -> copy_texture pass ~src:mip ~dst:thin);
          invalid (fun () -> copy_texture ~cycle:true pass ~src:mip ~dst:dest);
          copy_texture pass ~src:mip ~dst:dest;
          copy_texture pass ~src:thin ~dst:(crop copied 0 1 1 1));
      blit_texture ~flip:Horizontal commands ~src:mip ~dst:enlarged
        ~load:(Clear bg);
      blit_texture ~filter:Linear commands ~src:mip ~dst:(crop scaled 4 3 1 1)
        ~load:Load);
  check
    (image_matches device copied (fun x y ->
         match (x, y) with
         | 1, 0 -> red
         | 2, 0 -> green
         | 0, 1 -> blue
         | _ -> bg))
    "GPU rectangular copy from two mip levels";
  check
    (image_matches device ~tolerance:1 scaled (fun x y ->
         if y = 3 && x = 4 then Color.rgb 128 128 0
         else if y >= 1 && y <= 2 && x >= 1 && x <= 4 then
           if x <= 2 then green else red
         else bg))
    "GPU flipped nearest blit, linear blit, and BGRA conversion";
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:source ~load:(Clear blue) ignore;
      with_color_pass commands ~target:copied ~load:(Clear bg) ignore;
      with_copy_pass commands (fun pass ->
          copy_texture ~cycle:true pass ~src:(crop source 0 0 3 2)
            ~dst:whole_copy);
      with_color_pass commands ~target:scaled ~load:(Clear bg) ignore;
      invalid (fun () ->
          blit_texture ~cycle:true commands ~src:mip ~dst:enlarged
            ~load:Dont_care);
      blit_texture ~cycle:true commands ~src:mip ~dst ~load:Dont_care);
  check
    (color_target_matches device copied blue ~tolerance:0)
    "Whole cycling GPU copy";
  check
    (image_matches device scaled (fun x _ -> if x < 3 then red else green))
    "Whole cycling GPU blit"

let offscreen_rendering device =
  let open Gpu in
  let clear = Color.rgb 5 10 15 and draw_color = Color.rgb 64 191 255 in
  let pipeline =
    with_triangle_shaders device (fun vertex fragment ->
        create_graphics_pipeline device ~format:Rgba8_unorm ~vertex ~fragment
          ~primitive:Triangle_list)
  in
  let@ pipeline = using release_graphics_pipeline pipeline in
  let@ target =
    using release_texture
      (create_texture ~mip_levels:2 device ~format:Rgba8_unorm
         ~usage:Color_target ~w:16 ~h:16)
  in
  let@ other_format =
    using release_texture
      (create_texture device ~format:Bgra8_unorm ~usage:Color_target ~w:1 ~h:1)
  in
  let@ spare = using cancel_command_buffer (acquire_command_buffer device) in
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:other_format ~load:Dont_care
        ~store:Discard (fun pass ->
          invalid (fun () -> bind_graphics_pipeline pass pipeline));
      invalid (fun () ->
          begin_render_pass ~mip_level:2 commands ~target ~load:Dont_care);
      invalid (fun () ->
          begin_render_pass ~cycle:true commands ~target ~load:Dont_care);
      with_color_pass ~mip_level:1 commands ~target ~load:(Clear clear) ignore;
      let ended =
        let@ pass = with_color_pass ~mip_level:1 commands ~target ~load:Load in
        check (render_pass_size pass = (8, 8)) "Offscreen mip pass size";
        Gc.full_major ();
        invalid (fun () -> release_texture target);
        invalid (fun () -> begin_copy_pass commands);
        invalid (fun () -> submit_command_buffer commands);
        invalid (fun () ->
            begin_render_pass spare ~target:other_format ~load:Dont_care);
        Domain.join
          (Domain.spawn (fun () -> invalid (fun () -> set_scissor pass None)));
        let viewport x w = Some (Frect.make ~x ~y:0. ~w ~h:4.) in
        set_viewport pass (viewport 0. 4.);
        set_scissor pass (Some (rect 2 2 1 1));
        invalid (fun () -> set_viewport pass (viewport nan 4.));
        invalid (fun () -> set_viewport pass (viewport 5. 4.));
        invalid (fun () -> set_scissor pass (Some (rect 7 7 2 1)));
        bind_graphics_pipeline pass pipeline;
        draw_primitives pass ~vertices:3;
        set_viewport pass None;
        set_scissor pass None;
        pass
      in
      end_render_pass ended;
      invalid (fun () -> render_pass_size ended);
      invalid (fun () -> set_scissor ended None));
  with_color_pass ~mip_level:1 spare ~target ~load:(Clear draw_color) ignore;
  cancel_command_buffer spare;
  check
    (image_matches device ~tolerance:1 ~mip_level:1 target (fun x y ->
         if x = 2 && y = 2 then draw_color else clear))
    "GPU load preserves the clear outside the viewport and scissor"

let offscreen_sampling device =
  let open Gpu in
  let black = Color.rgb 0 0 0 and red = Color.rgb 255 0 0 in
  let make ?mip_levels w h =
    create_texture ?mip_levels device ~w ~h ~format:Rgba8_unorm
      ~usage:Sampled_color_target
  in
  let@ pipeline =
    using release_graphics_pipeline
      (resource_pipeline device ~format:Rgba8_unorm)
  in
  let@ source = using release_texture (make ~mip_levels:2 4 4) in
  let@ target = using release_texture (make 1 1) in
  invalid (fun () -> create_sampler ~max_mip_level:15 device ~filter:Nearest);
  let@ mip =
    using release_sampler
      (create_sampler ~max_mip_level:1 device ~filter:Nearest)
  in
  let@ base = using release_sampler (create_sampler device ~filter:Nearest) in
  submit_gpu device (fun commands ->
      with_color_pass commands ~target:source ~load:(Clear black) ignore;
      with_color_pass ~mip_level:1 commands ~target:source ~load:(Clear red)
        ignore;
      with_color_pass commands ~target ~load:(Clear red) ignore;
      invalid (fun () ->
          begin_render_pass ~cycle:true commands ~target ~load:Load);
      with_color_pass ~cycle:true commands ~target ~load:(Clear black) ignore;
      push_uniform_data commands ~stage:Vertex ~slot:0
        (uniform_coordinates 0.5 0.5 1. 0.);
      let fragment = uniform_coordinates 0.5 0.5 0.5 0.5 in
      push_uniform_data commands ~stage:Fragment ~slot:0 fragment;
      blit_texture commands ~src:(texture_region source)
        ~dst:(texture_region target) ~load:Load;
      with_color_pass commands ~target ~load:Load (fun pass ->
          bind_graphics_pipeline pass pipeline;
          invalid (fun () ->
              bind_samplers pass ~stage:Vertex [| (target, mip) |]);
          invalid (fun () ->
              bind_samplers pass ~stage:Fragment
                [| (source, base); (target, base) |]);
          bind_samplers pass ~stage:Vertex [| (source, mip) |];
          bind_samplers pass ~stage:Fragment
            [| (source, base); (source, base) |];
          invalid (fun () -> draw_primitives pass ~vertices:3);
          push_uniform_data commands ~stage:Fragment ~slot:0 fragment;
          draw_primitives pass ~vertices:3);
      release_texture source);
  check
    (color_target_matches device target red ~tolerance:0)
    "A later pass samples the mip rendered by an earlier pass"

let sample_generated_mips device =
  let open Gpu in
  let@ source =
    using release_texture
      (create_texture ~mip_levels:3 device ~format:Rgba8_unorm
         ~usage:Sampled_color_target ~w:4 ~h:4)
  in
  let@ target =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:1 ~h:1)
  in
  let@ pipeline =
    using release_graphics_pipeline
      (resource_pipeline device ~format:Rgba8_unorm)
  in
  let@ zoom =
    using release_sampler
      (create_sampler ~max_mip_level:2 ~mipmap_filter:Linear device
         ~filter:Nearest)
  in
  let@ base = using release_sampler (create_sampler device ~filter:Nearest) in
  let pattern x y =
    let r = if x < 2 && y < 2 && (x + y) mod 2 = 0 then 0 else 128 in
    Color.rgb r 0 0
  in
  submit_gpu device (fun commands ->
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:64)
      in
      write_upload_buffer upload (packed_bytes (image_bytes ~w:4 ~h:4 pattern));
      with_copy_pass commands (fun pass ->
          upload_to_texture pass ~src:upload ~dst:source);
      let vertex = uniform_coordinates 0.125 0.125 1.5 0. in
      let fragment = uniform_coordinates 0.125 0.125 0.875 0.875 in
      push_uniform_data commands ~stage:Vertex ~slot:0 vertex;
      push_uniform_data commands ~stage:Fragment ~slot:0 fragment;
      generate_mipmaps commands source;
      with_color_pass commands ~target ~load:Dont_care (fun pass ->
          bind_graphics_pipeline pass pipeline;
          bind_samplers pass ~stage:Vertex [| (source, zoom) |];
          bind_samplers pass ~stage:Fragment
            [| (source, base); (source, base) |];
          invalid (fun () -> draw_primitives pass ~vertices:3);
          push_uniform_data commands ~stage:Fragment ~slot:0 fragment;
          draw_primitives pass ~vertices:3);
      release_texture source);
  (* The top-left pixel of level 1 is 64. Level 2 averages that with three
     pixels of 128 and gives 112. At LOD 1.5 the shader samples their mix. *)
  check
    (color_target_matches device target (Color.rgb 88 0 128) ~tolerance:1)
    "Sample and blend generated mips during zoom-out"

let sampler_modes device =
  let open Gpu in
  let@ source =
    using release_texture
      (create_texture ~mip_levels:2 device ~format:Rgba8_unorm ~usage:Sampled
         ~w:2 ~h:2)
  in
  let@ target =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:1 ~h:1)
  in
  let@ pipeline =
    using release_graphics_pipeline
      (resource_pipeline device ~format:Rgba8_unorm)
  in
  let@ tiled =
    using release_sampler
      (create_sampler ~max_mip_level:1 ~mipmap_filter:Linear ~address_u:Repeat
         ~address_v:Mirrored_repeat ~address_w:Repeat device ~filter:Nearest)
  in
  let@ clamp = using release_sampler (create_sampler device ~filter:Nearest) in
  submit_gpu device (fun commands ->
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:16)
      in
      with_copy_pass commands (fun pass ->
          write_upload_buffer upload
            (packed_bytes
               (Bytes.of_string
                  "\000\000\000\255\240\000\000\255\080\000\000\255\160\000\000\255"));
          upload_to_texture pass ~src:upload ~dst:source;
          write_upload_buffer upload
            (packed_bytes (Bytes.of_string "\120\000\000\255"));
          upload_to_texture ~mip_level:1 pass ~src:upload ~dst:source);
      push_uniform_data commands ~stage:Vertex ~slot:0
        (uniform_coordinates 1.25 1.25 0.25 0.);
      push_uniform_data commands ~stage:Fragment ~slot:0
        (uniform_coordinates 1.25 1.25 1.25 1.25);
      with_color_pass commands ~target ~load:Dont_care (fun pass ->
          bind_graphics_pipeline pass pipeline;
          bind_samplers pass ~stage:Vertex [| (source, tiled) |];
          bind_samplers pass ~stage:Fragment
            [| (source, tiled); (source, clamp) |];
          draw_primitives pass ~vertices:3));
  (* Repeat gives U = 0.25. Mirrored repeat gives V = 0.75. The pixel is
     red 80. At LOD 0.25, the mix with red 120 gives 90. The clamp gives 160. *)
  check
    (color_target_matches device target (Color.rgb 90 80 160) ~tolerance:1)
    "Sampler address modes and linear mip filtering"

let renderer_devices device context =
  let open Gpu in
  let@ window =
    using Window.destroy
      (Window.create context ~title:"GPU renderer" ~w:32 ~h:24)
  in
  let exercise renderer =
    Renderer.set_draw_color renderer (Color.rgb 16 32 64);
    Renderer.clear renderer;
    Renderer.present renderer
  in
  using Renderer.destroy (Renderer.create_gpu ~device window) (fun renderer ->
      check
        (Option.get (Renderer.gpu_device renderer) == device)
        "Supplied GPU device";
      invalid (fun () -> destroy_device device);
      invalid (fun () -> Window.destroy window);
      invalid (fun () -> claim_window device window);
      invalid (fun () -> Renderer.create_gpu window);
      exercise renderer);
  check (driver device <> "") "Supplied device survives its renderer";
  using release_window (claim_window device window) (fun _ ->
      invalid (fun () -> Renderer.create_gpu ~device window));
  using Renderer.destroy (Renderer.create ~driver:"gpu" window) (fun renderer ->
      exercise renderer;
      let borrowed = Option.get (Renderer.gpu_device renderer) in
      Gc.compact ();
      check
        (Option.get (Renderer.gpu_device renderer) == borrowed)
        "Stable borrowed GPU handle";
      invalid (fun () -> destroy_device borrowed);
      Domain.join
        (Domain.spawn (fun () ->
             invalid (fun () -> Renderer.gpu_device renderer)));
      using Renderer.destroy
        (Renderer.create_gpu_offscreen ~device:borrowed context) (fun other ->
          check
            (Option.get (Renderer.gpu_device other) == borrowed)
            "Share a borrowed device";
          invalid (fun () -> Renderer.destroy renderer));
      using release_sampler (create_sampler borrowed ~filter:Nearest) (fun _ ->
          invalid (fun () -> Renderer.destroy renderer));
      Renderer.destroy renderer;
      invalid (fun () -> driver borrowed);
      invalid (fun () -> Renderer.gpu_device renderer));
  using Renderer.destroy (Renderer.create ~driver:"software" window)
    (fun renderer ->
      check
        (Renderer.gpu_device renderer = None)
        "Software renderer has no GPU device");
  let capture =
    let@ renderer =
      using Renderer.destroy (Renderer.create_gpu_offscreen context)
    in
    check (Renderer.output_size renderer = (0, 0)) "No default offscreen output";
    invalid (fun () -> Renderer.clear renderer);
    invalid (fun () -> Renderer.read_pixels renderer);
    invalid (fun () -> Renderer.present renderer);
    let@ target =
      using Texture.destroy (Texture.create_target renderer ~w:3 ~h:2)
    in
    Renderer.set_target renderer (Some target);
    check
      (Renderer.current_output_size renderer = (3, 2))
      "Offscreen target size";
    exercise renderer;
    let borrowed = Option.get (Renderer.gpu_device renderer) in
    if List.mem Spirv (shader_formats borrowed) then (
      let@ fragment =
        using release_shader
          (create_shader borrowed ~stage:Fragment ~format:Spirv
             (shader_code "mesh.frag.spv"))
      in
      let@ state =
        using Renderer.destroy_gpu_render_state
          (Renderer.create_gpu_render_state renderer ~draw:Untextured ~fragment)
      in
      Renderer.set_gpu_render_state renderer (Some state);
      Renderer.fill_rect renderer (Frect.make ~x:0. ~y:0. ~w:3. ~h:2.));
    Renderer.read_pixels renderer
  in
  using Surface.destroy capture (fun capture ->
      check (Surface.size capture = (3, 2)) "Detached offscreen capture size";
      let data = byte_buffer 24 in
      Surface.read_rgba capture data;
      check
        (bytes_match data
           (String.concat "" (List.init 6 (fun _ -> "\016\032\064\255"))))
        "Detached offscreen capture pixels")

let renderer_states device context =
  let open Gpu in
  let create = Renderer.create_gpu_offscreen ~device context in
  let@ renderer = using Renderer.destroy create in
  let@ other =
    using Renderer.destroy (Renderer.create_gpu_offscreen ~device context)
  in
  let@ target =
    using Texture.destroy (Texture.create_target renderer ~w:8 ~h:2)
  in
  Renderer.set_target renderer (Some target);
  let@ image =
    using Texture.destroy (Texture.create_streaming renderer ~w:1 ~h:1)
  in
  Texture.update image
    (packed_bytes (Bytes.of_string "\200\160\120\255"))
    ~pitch:4;
  Texture.set_blend_mode image Blend_mode.None;
  let@ mask = using release_texture (create_sampled_texture device ~w:1 ~h:1) in
  let@ sampler =
    using release_sampler (create_sampler device ~filter:Nearest)
  in
  submit_gpu device (fun commands ->
      let@ upload =
        using release_upload_buffer (create_upload_buffer device ~size:4)
      in
      write_upload_buffer upload
        (packed_bytes (Bytes.of_string "\255\128\255\255"));
      with_copy_pass commands (fun pass ->
          upload_to_texture pass ~src:upload ~dst:mask));
  let@ fragment =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv ~samplers:2
         ~uniform_buffers:2
         (shader_code "renderer_effect.frag.spv"))
  in
  let make ?samplers () =
    Renderer.create_gpu_render_state ?samplers renderer ~draw:Textured ~fragment
  in
  let destroy = Renderer.destroy_gpu_render_state in
  let set state = Renderer.set_gpu_render_state renderer state in
  let uniform = Renderer.set_gpu_render_state_fragment_uniforms in
  let region x = Frect.make ~x ~y:0. ~w:2. ~h:2. in
  let draw x = Texture.draw ~dst:(region x) renderer image in
  let@ no_sampling =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w:1 ~h:1)
  in
  invalid (fun () -> make ());
  invalid (fun () -> make ~samplers:[| (no_sampling, sampler) |] ());
  let@ foreign_device =
    using destroy_device
      (create_device ~driver:(driver device) context [ Spirv ])
  in
  let@ foreign =
    using release_sampler (create_sampler foreign_device ~filter:Nearest)
  in
  invalid (fun () -> make ~samplers:[| (mask, foreign) |] ());
  let@ foreign_shader =
    using release_shader
      (create_shader foreign_device ~stage:Fragment ~format:Spirv ~samplers:2
         ~uniform_buffers:2
         (shader_code "renderer_effect.frag.spv"))
  in
  invalid (fun () ->
      Renderer.create_gpu_render_state
        ~samplers:[| (mask, sampler) |]
        renderer ~draw:Textured ~fragment:foreign_shader);
  let pairs = [| (mask, sampler) |] in
  let@ state = using destroy (make ~samplers:pairs ()) in
  let@ shared =
    using destroy
      (Renderer.create_gpu_render_state ~samplers:pairs other ~draw:Textured
         ~fragment)
  in
  pairs.(0) <- (no_sampling, foreign);
  invalid (fun () -> Renderer.destroy renderer);
  invalid (fun () -> release_shader fragment);
  invalid (fun () -> release_texture mask);
  invalid (fun () -> release_sampler sampler);
  invalid (fun () -> Renderer.set_gpu_render_state other (Some state));
  invalid (fun () -> set (Some state));
  let red = uniform_coordinates 1. 0. 0. 1. in
  let green = uniform_coordinates 0. 1. 0. 1. in
  invalid (fun () -> uniform state ~slot:(-1) red);
  invalid (fun () -> uniform state ~slot:2 red);
  invalid (fun () -> uniform state ~slot:0 (byte_buffer 3));
  uniform state ~slot:1 (uniform_coordinates 0. 0. 1. 0.);
  invalid (fun () -> set (Some state));
  uniform state ~slot:0 red;
  Bigarray.Array1.blit green red;
  set (Some state);
  Domain.join
    (Domain.spawn (fun () ->
         invalid (fun () -> uniform state ~slot:0 green);
         invalid (fun () -> set None);
         invalid (fun () -> destroy state)));
  Gc.compact ();
  Renderer.set_draw_color renderer (Color.rgb 0 0 0);
  Renderer.clear renderer;
  invalid (fun () -> Renderer.fill_rect renderer (region 0.));
  draw 0.;
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      with_color_pass commands ~target:no_sampling ~load:Dont_care (fun _ ->
          invalid (fun () -> uniform state ~slot:0 green);
          invalid (fun () -> Renderer.read_pixels renderer);
          invalid (fun () -> Renderer.set_target renderer None);
          invalid (fun () -> destroy state)));
  uniform state ~slot:0 green;
  draw 2.;
  destroy state;
  invalid (fun () -> set (Some state));
  invalid (fun () -> uniform state ~slot:0 green);
  invalid (fun () -> release_shader fragment);
  destroy shared;
  release_shader fragment;
  Renderer.destroy other;
  invalid (fun () -> make ~samplers:[| (mask, sampler) |] ());
  draw 4.;
  let@ fill_shader =
    using release_shader
      (create_shader device ~stage:Fragment ~format:Spirv ~samplers:1
         (shader_code "renderer_fill.frag.spv"))
  in
  let@ fill =
    using destroy
      (Renderer.create_gpu_render_state
         ~samplers:[| (mask, sampler) |]
         renderer ~draw:Untextured ~fragment:fill_shader)
  in
  set (Some fill);
  invalid (fun () -> draw 6.);
  Renderer.set_draw_color renderer (Color.rgb 128 128 32);
  Renderer.fill_rect renderer (region 6.);
  set None;
  (* The queued fill still uses this state after it is unset. *)
  destroy fill;
  release_shader fill_shader;
  release_sampler sampler;
  release_texture mask;
  Renderer.present renderer;
  let@ pixels = using Surface.destroy (Renderer.read_pixels renderer) in
  let actual = byte_buffer 64 in
  Surface.read_rgba pixels actual;
  let row =
    "\200\000\255\255\200\000\255\255\000\080\255\255\000\080\255\255\200\160\120\255\200\160\120\255\128\064\032\255\128\064\032\255"
  in
  check
    (bytes_match ~tolerance:1 actual (row ^ row))
    "Queued draws keep their state and their previous uniforms"

let hidden_window device claim =
  let open Gpu in
  using cancel_command_buffer (acquire_command_buffer device) (fun commands ->
      match
        begin_swapchain_render_pass commands claim ~clear:(Color.rgb 0 0 0)
      with
      | None -> ()
      | Some pass ->
          end_render_pass pass;
          submit_command_buffer commands)

let window device context =
  using Window.destroy (Window.create context ~title:"SDL GPU test" ~w:64 ~h:48)
    (fun window ->
      using Renderer.destroy (Renderer.create ~driver:"software" window)
        (fun _ -> invalid (fun () -> Gpu.claim_window device window));
      using Gpu.release_window (Gpu.claim_window device window) (fun claim ->
          Gc.full_major ();
          let color = Color.rgb 0 0 0 in
          invalid (fun () -> Window.destroy window);
          invalid (fun () -> Gpu.destroy_device device);
          invalid (fun () -> Gpu.claim_window device window);
          invalid (fun () -> Renderer.create window);
          Domain.join
            (Domain.spawn (fun () ->
                 invalid (fun () -> Gpu.release_window claim);
                 invalid (fun () -> Gpu.clear_and_present claim color)));
          frames claim;
          wrong_device device context claim;
          render_pass device claim;
          depth_window device claim;
          multisample_window device context claim;
          stencil_window device claim;
          multisample_stencil_window device claim;
          if List.mem Gpu.Spirv (Gpu.shader_formats device) then (
            triangle device context claim;
            mesh device claim;
            instanced_geometry device context claim;
            blending device claim;
            shader_resources device context claim)
          else
            Printf.eprintf
              "Skipping GPU drawing tests: SPIR-V is not supported\n%!";
          Gpu.wait_idle device;
          Window.hide window;
          ignore (Gpu.clear_and_present claim color);
          hidden_window device claim;
          Gpu.release_window claim;
          invalid (fun () -> Gpu.clear_and_present claim color));
      Window.show window;
      using Gpu.release_window (Gpu.claim_window device window) frames;
      using Renderer.destroy (Renderer.create ~driver:"software" window)
        (fun _ -> ()))

let () =
  with_init [ Video ] (fun context ->
      let formats = Gpu.[ Spirv; Dxbc; Dxil; Msl; Metallib ] in
      check
        (Gpu.supports_shader_formats context formats)
        "No SDL GPU driver is available";
      using Gpu.destroy_device (Gpu.create_device ~debug:true context formats)
        (fun device ->
          invalid (fun () -> quit context);
          check (List.mem (Gpu.driver device) (Gpu.drivers ())) "Device driver";
          check (Gpu.shader_formats device <> []) "Device shader formats";
          command_buffers device;
          buffer_uploads device;
          buffer_downloads device;
          sampled_handles device;
          texture_upload_formats device;
          partial_texture_uploads device;
          partial_r8_uploads device;
          texture_downloads device;
          texture_mipmaps device;
          srgb_mipmaps device;
          texture_copies device;
          depth_targets device context;
          color_target_clears device;
          if List.mem Gpu.Spirv (Gpu.shader_formats device) then (
            shader_checks device;
            compute_buffers device context;
            compute_images device;
            graphics_storage device context;
            offscreen_rendering device;
            depth_rendering device;
            stencil_rendering device;
            multisampling device context;
            multisample_stencil_rendering device;
            color_target_rendering device;
            offscreen_sampling device;
            sample_generated_mips device;
            sampler_modes device;
            renderer_states device context);
          renderer_devices device context;
          window device context;
          Gpu.destroy_device device;
          invalid (fun () -> Gpu.wait_idle device);
          invalid (fun () -> Gpu.acquire_command_buffer device)))
