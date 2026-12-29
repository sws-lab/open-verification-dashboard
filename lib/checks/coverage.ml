type mode = [ `No | `Implicit | `Explicit | `Only ]

let modes : (string * mode) list = [
  "no", `No; "implicit", `Implicit; "explicit", `Explicit; "only", `Only
]

module Ranges = Set.Make (Range)

type t = {
  executable : Ranges.t;
  reachable : Ranges.t;
}

(* Correct because validation guarantees reachable \subset executable *)
let is_empty t = Ranges.is_empty t.executable

type status = NotCovered | Unreachable | Live

let group match_range ranges =
  match match_range with
  | `Direct -> ranges
  | `Overlap ->
    let groups = RangeGrouping.group match_range ~range:Fun.id (Ranges.elements ranges) in
    List.fold_left (fun acc (range, _) -> Ranges.add range acc) Ranges.empty groups

let matches match_range ranges range =
  match match_range with
  | `Direct -> Ranges.mem range ranges
  | `Overlap ->
    (* Merged ranges are disjoint, so their ends are ordered as well.
       Only the first range that doesn't end before the query can match. *)
    match Ranges.find_first_opt (fun r -> Range.compare_overlap r range >= 0) ranges with
    | Some r -> RangeGrouping.matches match_range r range
    | None -> false

(** Returns a function that classifies source ranges (of ordinary category check)
    according to the given coverage information and range matching mode.
    An overlap with live code takes precedence over an overlap with unreachable code (TODO: is this an issue?). *)
let lookup match_range coverage =
  let executable = group match_range coverage.executable in
  let reachable = group match_range coverage.reachable in
  let classify range =
    if matches match_range reachable range then Live
    else if matches match_range executable range then Unreachable
    else NotCovered
  in
  classify

(** Extract executable and reachable program points from the given checks and report duplicates.
    Executable and reachable pairs within one report always require exact range equality.
    Returns an error containing the first reachable range without an exactly matching executable range.
    The comparison's range matching mode does not apply here. TODO: too strict of an assumption? *)
let extract ~on_duplicate checks =
  let add (executable, reachable) (c : Check.t) =
    let insert ranges =
      if Ranges.mem c.range ranges then on_duplicate c.category c.range;
      Ranges.add c.range ranges
    in
    match c.category with
    | Executable -> insert executable, reachable
    | Reachable -> executable, insert reachable
    | _ -> executable, reachable
  in
  let executable, reachable =
    List.fold_left add (Ranges.empty, Ranges.empty) checks
  in
  let unmatched = Ranges.diff reachable executable in
  match Ranges.min_elt_opt unmatched with
  | Some range -> Error range
  | None -> Ok { executable; reachable }
