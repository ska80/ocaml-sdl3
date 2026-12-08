module Timer = Sdl3.Timer

let rejects_negative ns =
  match Timer.delay_precise_ns ns with
  | exception Invalid_argument _ -> ()
  | () -> failwith "The precise delay accepted a negative duration."

let check_wait () =
  let duration_ns = 200_000L in
  let start = Timer.ticks_ns () in
  Timer.delay_precise_ns duration_ns;
  if Int64.sub (Timer.ticks_ns ()) start < duration_ns then
    failwith "The precise delay returned before the requested duration."

let () =
  rejects_negative (-1L);
  rejects_negative Int64.min_int;
  Timer.delay_precise_ns 0L;
  check_wait ();
  Domain.join (Domain.spawn check_wait)
