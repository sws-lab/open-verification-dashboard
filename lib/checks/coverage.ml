module Ranges = Set.Make (Range)

type t = {
  match_range : RangeGrouping.mode;
  executable : Ranges.t;
  reachable : Ranges.t;
}

type status = NotCovered | Unreachable | Live | InternalConflict

let group mode ranges =
  RangeGrouping.group mode ~range:Fun.id (Ranges.elements ranges)
  |> List.fold_left (fun acc (range, _) -> Ranges.add range acc) Ranges.empty

let matches t ranges range =
  match t.match_range with
  | `Direct -> Ranges.mem range ranges
  | `Overlap ->
    (* Merged ranges are disjoint, so their ends are ordered as well.
       Only the first range that doesn't end before the query can match. *)
    match Ranges.find_first_opt (fun r -> Range.compare_overlap r range >= 0) ranges with
    | Some r -> RangeGrouping.matches t.match_range r range
    | None -> false

let lookup t range =
  match matches t t.executable range, matches t t.reachable range with
  | false, false -> NotCovered
  | true, false -> Unreachable
  | true, true -> Live
  | false, true -> InternalConflict

(** Detect repeated markers per report and category before merging. Validate
    each original Reachable range so a neighbouring marker cannot hide it. *)
let extract ~match_range ~on_duplicate ~on_conflict checks =
  let markers, ordinary =
    List.partition (fun (c : Check.t) -> Category.is_coverage c.category) checks
  in
  match markers with
  | [] -> None, ordinary
  | _ ->
    let add (executable, reachable) (c : Check.t) =
      let insert ranges =
        if Ranges.mem c.range ranges then on_duplicate c.category c.range;
        Ranges.add c.range ranges
      in
      match c.category with
      | Executable -> insert executable, reachable
      | Reachable -> executable, insert reachable
      | _ -> assert false
    in
    let executable, reachable =
      List.fold_left add (Ranges.empty, Ranges.empty) markers
    in
    let group = group match_range in
    let t = { match_range; executable = group executable; reachable = group reachable } in
    Ranges.iter (fun range ->
        if not (matches t t.executable range) then on_conflict range)
      reachable;
    Some t, ordinary
