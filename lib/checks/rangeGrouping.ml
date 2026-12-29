type mode = [ `Direct | `Overlap ]

let matches mode =
  match mode with
  | `Direct -> Range.equal
  | `Overlap -> Range.overlap

(** Group arbitrary items by their source ranges, in reverse range order.
    Sorting by file, start and end keeps exact matches adjacent. In overlap
    mode, testing against the accumulated union gives transitive groups. *)
let group mode ~range items =
  let sorted = List.sort (fun a b -> Range.compare (range a) (range b)) items in
  List.fold_left (fun groups item ->
      let r = range item in
      match groups with
      | (prev, members) :: rest when matches mode prev r ->
        (Range.union prev r, item :: members) :: rest
      | _ -> (r, [item]) :: groups)
    [] sorted
