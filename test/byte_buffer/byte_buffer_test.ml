open Sdl3

let require condition message = if not condition then failwith message

let buffer length =
  Bigarray.Array1.create Bigarray.int8_unsigned Bigarray.c_layout length

let bytes b = String.init (Bigarray.Array1.dim b) (fun i -> Char.chr b.{i})

let invalid f =
  match f () with
  | exception Invalid_argument _ -> ()
  | () -> failwith "The byte copy accepted an invalid range."

let () =
  let source = String.init 256 Char.chr in
  let target = buffer 260 in
  Bigarray.Array1.fill target 193;
  Byte_buffer.blit_string source ~src_pos:0 target ~dst_pos:2 ~length:256;
  require
    (bytes target = "\193\193" ^ source ^ "\193\193")
    "The copy changed bytes outside its destination range.";
  let window = Bigarray.Array1.sub target 17 5 in
  Byte_buffer.blit_string source ~src_pos:9 window ~dst_pos:1 ~length:3;
  require
    (bytes window = "\015\009\010\011\019")
    "A subarray copy used the wrong offset.";
  let before = bytes target in
  List.iter
    (fun (src_pos, dst_pos, length) ->
      invalid (fun () ->
          Byte_buffer.blit_string source ~src_pos target ~dst_pos ~length))
    [
      (-1, 0, 1);
      (0, -1, 1);
      (0, 0, -1);
      (257, 0, 0);
      (0, 261, 0);
      (256, 0, 1);
      (0, 260, 1);
      (255, 0, 2);
      (0, 259, 2);
      (max_int, 1, 1);
      (1, max_int, 1);
      (31, 21, max_int);
    ];
  Byte_buffer.blit_string source ~src_pos:256 target ~dst_pos:260 ~length:0;
  Byte_buffer.blit_string "" ~src_pos:0 (buffer 0) ~dst_pos:0 ~length:0;
  require (bytes target = before) "An invalid or empty copy changed data.";
  let worker =
    Domain.spawn (fun () ->
        let owned = buffer 256 in
        Byte_buffer.blit_string source ~src_pos:0 owned ~dst_pos:0 ~length:256;
        bytes owned)
  in
  require (Domain.join worker = source) "A worker copy changed the pixels."
