open Sdl3
module Scene = Rift_scene

let using = Scene.using

let ( let@ ) scope f = scope f

type options = {
  width : int;
  height : int;
  particles : int;
  seed : int;
  mode : Scene.mode;
  frames : int option;
  capture : string option;
  check : bool;
}

let options () =
  let width = ref 960 and height = ref 600 in
  let particles = ref 16_384 and seed = ref 73 in
  let mode = ref Scene.Smooth and frames = ref None and capture = ref None in
  let check = ref false in
  let set_bounded label lo hi target n =
    if n < lo || n > hi then
      raise (Arg.Bad (Printf.sprintf "%s must be in [%d, %d]" label lo hi));
    target := n
  in
  let set_mode = function
    | "smooth" -> mode := Scene.Smooth
    | "bloom" -> mode := Scene.Bloom
    | _ -> raise (Arg.Bad "Use smooth or bloom for --mode")
  in
  Arg.parse
    [
      ( "--width",
        Arg.Int (set_bounded "Width" 64 2560 width),
        "Internal image width" );
      ( "--height",
        Arg.Int (set_bounded "Height" 64 1440 height),
        "Internal image height" );
      ( "--particles",
        Arg.Int (set_bounded "Particle count" 64 65_536 particles),
        "Spark capacity" );
      ( "--seed",
        Arg.Int (set_bounded "Seed" 0 1_000_000 seed),
        "Spark pattern seed" );
      ( "--mode",
        Arg.Symbol ([ "smooth"; "bloom" ], set_mode),
        "Start in this mode" );
      ( "--frames",
        Arg.Int
          (fun n ->
            if n < 1 then raise (Arg.Bad "Use a positive frame count");
            frames := Some n),
        "Stop after this many frames" );
      ( "--capture",
        Arg.String (fun path -> capture := Some path),
        "Draw offscreen and save a PPM" );
      ( "--check",
        Arg.Set check,
        "Run both modes offscreen and check their output" );
    ]
    (fun arg -> raise (Arg.Bad ("Unexpected argument: " ^ arg)))
    "rift_observatory [--mode smooth|bloom] [--frames COUNT]";
  if !check && Option.is_some !capture then
    raise (Arg.Bad "Use either --check or --capture");
  {
    width = !width;
    height = !height;
    particles = !particles;
    seed = !seed;
    mode = !mode;
    frames = !frames;
    capture = !capture;
    check = !check;
  }

let seconds () = Int64.to_float (Timer.ticks_ns ()) *. 1e-9

let clamp lo hi x = max lo (min hi x)

type controls = {
  mutable running : bool;
  mutable dragging : bool;
  mutable drag_distance : float;
  mutable camera : Scene.camera;
  mutable mode : Scene.mode;
  mutable paused : bool;
  mutable time : float;
  mutable pulse_start : float;
}

let handle_event controls ~space ~b ~home (event : Event.t) =
  match event.kind with
  | Quit | Window { change = Close_requested; _ } -> controls.running <- false
  | Key { scancode; down = true; repeat = false; _ } ->
      if scancode = Scancode.escape then controls.running <- false
      else if scancode = b then
        controls.mode <-
          (match controls.mode with
          | Scene.Smooth -> Scene.Bloom
          | Scene.Bloom -> Scene.Smooth)
      else if scancode = space then controls.paused <- not controls.paused
      else if scancode = home then controls.camera <- Scene.initial_camera
  | Mouse_button { button = Left; down = true; _ } ->
      controls.dragging <- true;
      controls.drag_distance <- 0.
  | Mouse_button { button = Left; down = false; _ } ->
      if controls.dragging && controls.drag_distance < 4. then
        controls.pulse_start <- controls.time;
      controls.dragging <- false
  | Mouse_motion { dx; dy; _ } when controls.dragging ->
      controls.drag_distance <-
        controls.drag_distance +. abs_float dx +. abs_float dy;
      let camera = controls.camera in
      controls.camera <-
        {
          camera with
          yaw = clamp (-1.16) 1.16 (camera.yaw -. (0.008 *. dx));
          pitch = clamp (-0.65) 0.65 (camera.pitch +. (0.008 *. dy));
        }
  | Mouse_wheel { y; flipped; _ } ->
      let dy = if flipped then -.y else y in
      let camera = controls.camera in
      controls.camera <-
        {
          camera with
          distance = clamp 5.4 11.0 (camera.distance *. exp (-0.09 *. dy));
        }
  | Window { change = Focus_lost; _ } -> controls.dragging <- false
  | _ -> ()

let viewport pass ~w ~h =
  let window_w, window_h = Gpu.render_pass_size pass in
  let width, height =
    if window_w * h >= window_h * w then (max 1 (window_h * w / h), window_h)
    else (window_w, max 1 (window_w * h / w))
  in
  Gpu.set_viewport pass
    (Some
       (Frect.make
          ~x:(float ((window_w - width) / 2))
          ~y:(float ((window_h - height) / 2))
          ~w:(float width) ~h:(float height)))

let draw_window device claim scene screen mode layer frame ~w ~h =
  let open Gpu in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  Scene.record commands scene layer frame;
  match begin_swapchain_render_pass commands claim ~clear:Scene.clear with
  | None -> false
  | Some pass ->
      Fun.protect
        ~finally:(fun () ->
          end_render_pass pass;
          submit_command_buffer commands)
        (fun () ->
          viewport pass ~w ~h;
          Scene.present pass screen mode layer;
          true)

let draw_texture device scene screen mode layer frame texture =
  let open Gpu in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  Scene.record commands scene layer frame;
  using end_render_pass
    (begin_render_pass commands ~target:texture ~load:(Clear Scene.clear))
    (fun pass -> Scene.present pass screen mode layer);
  submit_command_buffer commands

let download device ~size record =
  let open Gpu in
  let@ buffer =
    using release_download_buffer (create_download_buffer device ~size)
  in
  let@ commands = using cancel_command_buffer (acquire_command_buffer device) in
  using end_copy_pass (begin_copy_pass commands) (fun pass ->
      record pass buffer);
  using release_fence (submit_and_acquire_fence commands) wait_fence;
  let data = Scene.byte_buffer size in
  read_download_buffer buffer data;
  data

let read_texture device ~w ~h texture =
  download device
    ~size:(4 * w * h)
    (fun pass dst ->
      Gpu.download_from_texture pass ~src:(Gpu.texture_region texture) ~dst)

let active_count device scene =
  let data =
    download device ~size:16 (fun pass dst ->
        Gpu.download_from_buffer pass ~src:scene.Scene.workload ~dst ~size:16)
  in
  let bytes = Bytes.init 4 (fun i -> Char.chr data.{i}) in
  Int32.to_int (Bytes.get_int32_ne bytes 0)

let save_ppm path ~w ~h pixels =
  let data = Bytes.create (3 * w * h) in
  for i = 0 to (w * h) - 1 do
    for channel = 0 to 2 do
      Bytes.set_uint8 data ((3 * i) + channel) pixels.{(4 * i) + channel}
    done
  done;
  Out_channel.with_open_bin path (fun channel ->
      Printf.fprintf channel "P6\n%d %d\n255\n" w h;
      Out_channel.output_bytes channel data)

let check_pixels label ~w ~h pixels =
  let sum x y =
    let p = 4 * ((y * w) + x) in
    pixels.{p} + pixels.{p + 1} + pixels.{p + 2}
  in
  let center = ref 0 and background = ref 0 and total = ref 0 in
  let sample_w = w / 8 and sample_h = h / 8 in
  for y = 0 to sample_h - 1 do
    for x = 0 to sample_w - 1 do
      center :=
        !center
        + sum ((w / 2) - (sample_w / 2) + x) ((h / 2) - (sample_h / 2) + y);
      background := !background + sum x y
    done
  done;
  if !center < !background + (20 * sample_w * sample_h) then
    failwith (label ^ ": the portal did not render above the background");
  for y = 0 to h - 1 do
    for x = 0 to w - 1 do
      total := !total + sum x y
    done
  done;
  !total

let set_frame options frame camera ~time ~pulse_age =
  Scene.set_frame frame ~w:options.width ~h:options.height ~camera ~time
    ~pulse_age ~capacity:options.particles ~seed:options.seed

let offscreen options device scene layers =
  let open Gpu in
  let w = options.width and h = options.height in
  let@ target =
    using release_texture
      (create_texture device ~format:Rgba8_unorm ~usage:Color_target ~w ~h)
  in
  let create ~vertex ~fragment =
    create_graphics_pipeline device ~format:Rgba8_unorm ~vertex ~fragment
      ~primitive:Triangle_list
  in
  let@ screen = Scene.with_screen device create in
  let frame = Scene.frame () in
  let draw mode ~time ~pulse_age =
    set_frame options frame Scene.initial_camera ~time ~pulse_age;
    draw_texture device scene screen mode (Scene.layer layers mode) frame target
  in
  if options.check then (
    draw Smooth ~time:1.2 ~pulse_age:0.12;
    let smooth =
      read_texture device ~w ~h target |> check_pixels "Smooth" ~w ~h
    in
    let burst = active_count device scene in
    draw Bloom ~time:1.2 ~pulse_age:0.12;
    let bloom =
      read_texture device ~w ~h target |> check_pixels "Bloom" ~w ~h
    in
    if bloom <= smooth then failwith "Bloom did not brighten the scene";
    draw Smooth ~time:3.2 ~pulse_age:2.12;
    let baseline = active_count device scene in
    if baseline < 1 || burst > options.particles || burst <= baseline then
      failwith "The pulse did not increase the indirect GPU workload";
    Printf.printf
      "Rift Observatory: Smooth (%dx), Bloom, pulse workload %d -> %d\n%!"
      layers.smooth.samples baseline burst)
  else
    match options.capture with
    | None -> assert false
    | Some file ->
        let frames = Option.value options.frames ~default:24 in
        for i = 0 to frames - 1 do
          let time = 0.9 +. (float i /. 60.) in
          draw options.mode ~time ~pulse_age:(time -. 0.72)
        done;
        save_ppm file ~w ~h (read_texture device ~w ~h target);
        Printf.printf "Saved %s (%s)\n%!" file (Scene.mode_name options.mode)

let interactive options sdl device scene (layers : Scene.layers) =
  let open Gpu in
  let w = options.width and h = options.height in
  let@ window =
    using Window.destroy
      (Window.create
         ~flags:[ Resizable; High_pixel_density ]
         sdl ~title:"Rift Observatory" ~w ~h)
  in
  let@ claim = using release_window (claim_window device window) in
  let create ~vertex ~fragment =
    create_swapchain_pipeline claim ~vertex ~fragment ~primitive:Triangle_list
  in
  let@ screen = Scene.with_screen device create in
  let controls =
    {
      running = true;
      dragging = false;
      drag_distance = 0.;
      camera = Scene.initial_camera;
      mode = options.mode;
      paused = false;
      time = 0.;
      pulse_start = -0.24;
    }
  in
  let title () =
    let mode =
      match controls.mode with
      | Scene.Smooth -> Printf.sprintf "Smooth %dx" layers.smooth.samples
      | Scene.Bloom -> "Bloom"
    in
    Window.set_title window
      ("Rift Observatory | " ^ mode ^ " | Drag: orbit | Click: pulse | B: mode")
  in
  title ();
  let space = Option.get (Scancode.of_name "Space") in
  let b = Option.get (Scancode.of_name "B") in
  let home = Option.get (Scancode.of_name "Home") in
  let handle event =
    let old_mode = controls.mode in
    handle_event controls ~space ~b ~home event;
    if controls.mode <> old_mode then title ()
  in
  let rec poll () =
    if controls.running then
      match Event.poll sdl with
      | None -> ()
      | Some event ->
          handle event;
          poll ()
  in
  let frame = Scene.frame () in
  let limit = Option.value options.frames ~default:max_int in
  let rec loop shown previous =
    if shown < limit && controls.running then (
      poll ();
      if controls.running then (
        let now = seconds () in
        let dt =
          if controls.paused then 0.
          else if Option.is_some options.frames then 1. /. 60.
          else clamp 0. 0.06 (now -. previous)
        in
        controls.time <- controls.time +. dt;
        let age = controls.time -. controls.pulse_start in
        set_frame options frame controls.camera ~time:controls.time
          ~pulse_age:age;
        let visibility = Window.visibility window in
        let drawn =
          if visibility.hidden || visibility.minimized then false
          else
            draw_window device claim scene screen controls.mode
              (Scene.layer layers controls.mode)
              frame ~w ~h
        in
        if not drawn then
          Option.iter handle (Event.wait_timeout sdl ~timeout_ms:16);
        loop (if drawn then shown + 1 else shown) now))
  in
  Fun.protect
    ~finally:(fun () -> wait_idle device)
    (fun () -> loop 0 (seconds ()))

let run options =
  let@ sdl = with_init [ Video ] in
  let@ device =
    using Gpu.destroy_device (Gpu.create_device ~debug:options.check sdl [ Spirv ])
  in
  let@ scene = Scene.with_scene device ~capacity:options.particles in
  let@ layers =
    Scene.with_layers device scene ~w:options.width ~h:options.height
  in
  if options.check || Option.is_some options.capture then
    Fun.protect
      ~finally:(fun () -> Gpu.wait_idle device)
      (fun () -> offscreen options device scene layers)
  else interactive options sdl device scene layers

let () =
  try run (options ())
  with
  | Arg.Bad message
  | Error message
  | Invalid_argument message
  | Sys_error message
  | Fun.Finally_raised (Error message)
  | Failure message
  ->
    Printf.eprintf "Rift Observatory: %s\n%!" message;
    exit 1
