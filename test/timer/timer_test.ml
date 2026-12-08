module Timer = Sdl3.Timer

let rejects_negative use =
  match use () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "A timer accepted a negative argument."

let check_wait () =
  let duration_ns = 200_000L in
  let start = Timer.ticks_ns () in
  Timer.delay_precise_ns duration_ns;
  if Int64.sub (Timer.ticks_ns ()) start < duration_ns then
    failwith "The precise delay returned before the requested duration."

let check_spin () =
  let max_spin_ns = 200_000L in
  let deadline_ns = Int64.add (Timer.ticks_ns ()) max_spin_ns in
  if
    (not (Timer.spin_until_ns ~deadline_ns ~max_spin_ns))
    || Timer.ticks_ns () < deadline_ns
  then failwith "The bounded spin did not reach a deadline within its limit."

let () =
  rejects_negative (fun () -> Timer.delay_precise_ns (-1L));
  rejects_negative (fun () -> Timer.delay_precise_ns Int64.min_int);
  rejects_negative (fun () ->
      Timer.spin_until_ns ~deadline_ns:(-1L) ~max_spin_ns:0L);
  rejects_negative (fun () ->
      Timer.spin_until_ns ~deadline_ns:0L ~max_spin_ns:(-1L));
  Timer.delay_precise_ns 0L;
  if not (Timer.spin_until_ns ~deadline_ns:0L ~max_spin_ns:0L) then
    failwith "The bounded spin refused a deadline that had passed.";
  if Timer.spin_until_ns ~deadline_ns:Int64.max_int ~max_spin_ns:0L then
    failwith "The bounded spin accepted a deadline beyond its guard.";
  check_wait ();
  check_spin ();
  Domain.join
    (Domain.spawn (fun () ->
         check_wait ();
         check_spin ()))
