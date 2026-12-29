open Ovd_checks
open Ppx_yojson_conv_lib.Yojson_conv.Primitives

type t = int array array [@@deriving yojson]

let pp ppf m =
  Format.pp_open_vbox ppf 0;
  Format.fprintf ppf "|           | @{<olive>Warning@} | @{<maroon>Error@} |  @{<green>Safe@} | @{<grey>Unreached@} |      @{<blue>Live@} |@,";
  Format.fprintf ppf "| --------- | ------: | ----: | ----: | --------: | --------: |@,";
  let pp_row name ppf row =
    Format.fprintf ppf "| %(%) | %7d | %5d | %5d | %9d | %9d |"
      name row.(0) row.(1) row.(2) row.(3) row.(4);
  in
  Format.fprintf ppf "%a@," (pp_row "@{<olive>Warning@}  ") m.(0);
  Format.fprintf ppf "%a@," (pp_row "@{<maroon>Error@}    ") m.(1);
  Format.fprintf ppf "%a@," (pp_row "@{<green>Safe@}     ") m.(2);
  Format.fprintf ppf "%a@," (pp_row "@{<grey>Unreached@}") m.(3);
  Format.fprintf ppf "%a" (pp_row "@{<blue>Live@}     ") m.(4);
  Format.pp_close_box ppf ()

let statuses = [|`Warning; `Error; `Safe; `Unreached; `Live|]

let create () = Array.make_matrix 5 5 0

(* Existing reports predate the Live row and column. *)
let t_of_yojson json =
  let m = t_of_yojson json in
  if Array.length m = 4 then (
    let result = create () in
    Array.iteri (fun i row -> Array.blit row 0 result.(i) 0 4) m;
    result
  ) else m

let add (matrix : t) status_po1 status_po2 =
  let po_status_to_id = function
    | `Warning -> 0
    | `Error -> 1
    | `Safe -> 2
    | `Unreached -> 3
    | `Live -> 4
  in
  let id1 = po_status_to_id status_po1 in
  let id2 = po_status_to_id status_po2 in
  matrix.(id1).(id2) <- matrix.(id1).(id2) + 1

let merge m1 m2 =
  Array.map2 (Array.map2 (+)) m1 m2

let add_conflict m (conflict: Conflict.t) =
  add m conflict.status_po1 conflict.status_po2

let status join m =
  (* for loops because there's no Array.fold_left2 *)
  let r = ref None in
  for i = 0 to 4 do
    for j = 0 to 4 do
      if m.(i).(j) > 0 then (
        let status = join statuses.(i) statuses.(j) in
        r := Some (Option.fold ~none:status ~some:(Status.join status) !r)
      )
    done
  done;
  !r

let optimistic_status = status Status.meet
let pessimistic_status = status Status.join

let selectivity ~warning ~error ~safe =
  let reachable = warning + error + safe in
  if reachable = 0 then
    None
  else
    Some (float_of_int safe /. float_of_int reachable)

let selectivity1 m =
  (* TODO: less hard-coding *)
  let warning = m.(0).(0) + m.(0).(1) + m.(0).(2) + m.(0).(3) + m.(0).(4) in
  let error = m.(1).(0) + m.(1).(1) + m.(1).(2) + m.(1).(3) + m.(1).(4) in
  let safe = m.(2).(0) + m.(2).(1) + m.(2).(2) + m.(2).(3) + m.(2).(4) in
  selectivity ~warning ~error ~safe

let selectivity2 m =
  (* TODO: less hard-coding *)
  let warning = m.(0).(0) + m.(1).(0) + m.(2).(0) + m.(3).(0) + m.(4).(0) in
  let error = m.(0).(1) + m.(1).(1) + m.(2).(1) + m.(3).(1) + m.(4).(1) in
  let safe = m.(0).(2) + m.(1).(2) + m.(2).(2) + m.(3).(2) + m.(4).(2) in
  selectivity ~warning ~error ~safe

let joint_selectivity m =
  (* TODO: less hard-coding *)
  let warning = m.(0).(0) in
  let error = m.(0).(1) + m.(1).(1) + m.(1).(0) in
  let safe = m.(0).(2) + m.(2).(2) + m.(2).(0) in
  selectivity ~warning ~error ~safe

let alignment m =
  (* TODO: less hard-coding *)
  assert (m.(3).(3) = 0);
  let agree = m.(0).(0) + m.(1).(1) + m.(2).(2) in
  let reachable = Array.fold_left (Array.fold_left (+)) 0 m in
  if reachable = 0 then
    None
  else
    Some (float_of_int agree /. float_of_int reachable)
