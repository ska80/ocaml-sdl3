open Sdl3

type vector = { x : float; y : float; z : float }

let vec x y z = { x; y; z }

let add a b = vec (a.x +. b.x) (a.y +. b.y) (a.z +. b.z)

let scale k p = vec (k *. p.x) (k *. p.y) (k *. p.z)

let sub a b = add a (scale (-1.) b)

let cross a b =
  vec
    ((a.y *. b.z) -. (a.z *. b.y))
    ((a.z *. b.x) -. (a.x *. b.z))
    ((a.x *. b.y) -. (a.y *. b.x))

let unit p = scale (1. /. sqrt ((p.x *. p.x) +. (p.y *. p.y) +. (p.z *. p.z))) p

let z_axis = vec 0. 0. 1.

let tau = 2. *. Float.pi

let add_float dst x = Buffer.add_int32_ne dst (Int32.bits_of_float x)

let add_vector dst p =
  add_float dst p.x;
  add_float dst p.y;
  add_float dst p.z

type t = { bytes : string; vertices : int }

let finish data (layout : Gpu.vertex_layout) =
  {
    bytes = Buffer.contents data;
    vertices = Buffer.length data / layout.stride;
  }

let metal_layout : Gpu.vertex_layout =
  {
    stride = 44;
    attributes =
      [
        { location = 0; format = Float32x3; offset = 0 };
        { location = 1; format = Float32x3; offset = 12 };
        { location = 2; format = Float32x4; offset = 24 };
        { location = 3; format = Float32; offset = 40 };
      ];
  }

let metal () =
  let data = Buffer.create 524_288 in
  let emit (r, g, b, emission) part p n =
    add_vector data p;
    add_vector data n;
    add_float data r;
    add_float data g;
    add_float data b;
    add_float data emission;
    add_float data part
  in
  let torus ~radius ~tube ~z ~paint ~part ~sides ~sections =
    let sample i j =
      let a = tau *. float i /. float sides in
      let b = tau *. float j /. float sections in
      let ca = cos a and sa = sin a in
      let cb = cos b and sb = sin b in
      let r = radius +. (tube *. cb) in
      (vec (r *. ca) (r *. sa) (z +. (tube *. sb)), vec (ca *. cb) (sa *. cb) sb)
    in
    let put (p, n) = emit paint part p n in
    for i = 0 to sides - 1 do
      for j = 0 to sections - 1 do
        let a = sample i j and b = sample (i + 1) j in
        let c = sample (i + 1) (j + 1) and d = sample i (j + 1) in
        put a;
        put b;
        put c;
        put a;
        put c;
        put d
      done
    done
  in
  let box ~angle ~radius ~z ~radial ~tangent ~axial ~paint ~part =
    let u = vec (cos angle) (sin angle) 0. in
    let v = vec (-.u.y) u.x 0. in
    let center = add (scale radius u) (vec 0. 0. z) in
    let face n d a sa b sb =
      let o = add center (scale d n) in
      let point x y = add o (add (scale (x *. sa) a) (scale (y *. sb) b)) in
      let p = point (-1.) (-1.) and q = point 1. (-1.) in
      let r = point 1. 1. and s = point (-1.) 1. in
      List.iter (fun p -> emit paint part p n) [ p; q; r; p; r; s ]
    in
    face u radial v tangent z_axis axial;
    face (scale (-1.) u) radial v tangent z_axis axial;
    face v tangent u radial z_axis axial;
    face (scale (-1.) v) tangent u radial z_axis axial;
    face z_axis axial u radial v tangent;
    face (scale (-1.) z_axis) axial u radial v tangent
  in
  let crystal ~radius ~height ~paint ~part =
    let top = vec 0. height 0. in
    let bottom = vec 0. (-.(0.74 *. height)) 0. in
    let edge =
      [|
        vec radius 0. 0.;
        vec 0. 0. (0.7 *. radius);
        vec (-.radius) 0. 0.;
        vec 0. 0. (-.radius);
      |]
    in
    let triangle a b c =
      let n = unit (cross (sub b a) (sub c a)) in
      List.iter (fun p -> emit paint part p n) [ a; b; c ]
    in
    for i = 0 to 3 do
      let a = edge.(i) and b = edge.((i + 1) mod 4) in
      triangle top a b;
      triangle bottom b a
    done
  in
  let steel = (0.17, 0.24, 0.32, 0.) in
  let copper = (0.55, 0.29, 0.12, 0.) in
  let amber = (0.98, 0.46, 0.13, 0.79) in
  let cyan = (0.12, 0.72, 0.81, 0.86) in
  torus ~radius:2.04 ~tube:0.18 ~z:0. ~paint:steel ~part:0. ~sides:96
    ~sections:16;
  torus ~radius:2.25 ~tube:0.079 ~z:(-0.08) ~paint:copper ~part:0. ~sides:96
    ~sections:12;
  torus ~radius:1.93 ~tube:0.032 ~z:0.14 ~paint:cyan ~part:0. ~sides:96
    ~sections:10;
  torus ~radius:2.165 ~tube:0.022 ~z:0.143 ~paint:amber ~part:0. ~sides:96
    ~sections:8;
  for i = 0 to 11 do
    let angle = tau *. float i /. 12. in
    box ~angle ~radius:2.22 ~z:0.015 ~radial:0.20 ~tangent:0.092 ~axial:0.17
      ~paint:steel ~part:0.;
    box ~angle ~radius:2.25 ~z:0.205 ~radial:0.115 ~tangent:0.05 ~axial:0.02
      ~paint:copper ~part:0.;
    box ~angle ~radius:2.43 ~z:0. ~radial:0.075 ~tangent:0.045 ~axial:0.05
      ~paint:amber ~part:0.
  done;
  for i = 0 to 31 do
    let angle = tau *. float i /. 32. in
    let paint = if i mod 4 = 0 then amber else cyan in
    box ~angle ~radius:2.014 ~z:0.184 ~radial:0.026 ~tangent:0.019 ~axial:0.013
      ~paint ~part:1.
  done;
  crystal ~radius:0.13 ~height:0.29 ~paint:(0.53, 0.28, 0.15, 0.38) ~part:2.;
  crystal ~radius:0.15 ~height:0.32 ~paint:(0.66, 0.26, 0.42, 0.18) ~part:3.;
  crystal ~radius:0.16 ~height:0.24 ~paint:(0.16, 0.55, 0.61, 0.31) ~part:4.;
  finish data metal_layout

let aperture_layout : Gpu.vertex_layout =
  {
    stride = 8;
    attributes = [ { location = 0; format = Float32x2; offset = 0 } ];
  }

let aperture_vertex data x y =
  add_float data x;
  add_float data y

let disc () =
  let sides = 96 in
  let data = Buffer.create (sides * 24) in
  for i = 0 to sides - 1 do
    let a = tau *. float i /. float sides in
    let b = tau *. float (i + 1) /. float sides in
    aperture_vertex data 0. 0.;
    aperture_vertex data (cos a) (sin a);
    aperture_vertex data (cos b) (sin b)
  done;
  finish data aperture_layout

let quad () =
  let data = Buffer.create 48 in
  List.iter
    (fun (x, y) -> aperture_vertex data x y)
    [ (-1., -1.); (1., -1.); (1., 1.); (-1., -1.); (1., 1.); (-1., 1.) ];
  finish data aperture_layout
