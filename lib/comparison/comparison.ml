open Ovd_checks

module AnalyzerId = Int
module AnalyzerMap = Map.Make (AnalyzerId)

module CategoryFile =
struct
  type t = Category.t * string [@@deriving ord]
end

module CategoryFileMap =
struct
  include Map.Make (CategoryFile)

  let of_checks checks =
    List.fold_left (fun acc (check: Check.t) ->
        let category_file = (check.category, check.range.file) in
        let group = Option.value (find_opt category_file acc) ~default:[] in
        add category_file (check :: group) acc (* reverses checks *)
      ) empty checks
end

module PreConflict =
struct
  type t = {
    category : Category.t;
    range : Range.t;
    analyzer_checks : Conflict.ChecksSet.t AnalyzerMap.t;
  }

  let status coverage_lookup pc analyzer_id =
    let checks = AnalyzerMap.find analyzer_id pc.analyzer_checks in
    let missing = Conflict.ChecksSet.is_empty checks in
    if Category.is_coverage pc.category then
      if missing then `Unreached else `Safe
    else if missing then
      match coverage_lookup with
      | None -> `Unreached
      | Some lookup -> lookup pc.category pc.range
    else
      let join_check (check : Conflict.ConflictCheck.t) acc = Status.join (Status.of_reachable check.status) acc in
      Conflict.ChecksSet.fold join_check checks `Unreached

  let to_conflict lookup1 lookup2 pc =
    let status_po1 = status lookup1 pc 1 in
    let status_po2 = status lookup2 pc 2 in
    let kind =
      match lookup1, lookup2, CrossStatus.of_statuses status_po1 status_po2 with
      (* Without coverage, Unreached only means the check is absent. *)
      | None, None, CoverageContradiction -> CrossStatus.CoverageDisagreement
      | _, _, kind -> kind
    in
    Conflict.{
      kind;
      category = pc.category;
      range = pc.range;
      from_po1 = AnalyzerMap.find 1 pc.analyzer_checks;
      status_po1;
      from_po2 = AnalyzerMap.find 2 pc.analyzer_checks;
      status_po2;
    }
end


module type S =
sig
  val compare: Check.t list -> Check.t list -> Conflict.t list
end

let compare ?lookup1 ?lookup2 match_range checks1 checks2 =
  let checks_of_file id (checks: Check.t list) =
    CategoryFileMap.of_checks checks
    |> CategoryFileMap.map (List.map (fun check -> (id, check)))
  in
  let empty = AnalyzerMap.of_seq (List.to_seq [
      1, Conflict.ChecksSet.empty;
      2, Conflict.ChecksSet.empty
    ]) in
  let to_conflict category (range, members) =
    let analyzer_checks =
      List.fold_left (fun acc (id, check) ->
          let check = Conflict.ConflictCheck.of_check check in
          let checks = Conflict.ChecksSet.add check (AnalyzerMap.find id acc) in
          AnalyzerMap.add id checks acc)
        empty members
    in
    PreConflict.to_conflict lookup1 lookup2 { category; range; analyzer_checks }
  in
  CategoryFileMap.union (fun _ a b -> Some (List.rev_append a b)) (checks_of_file 1 checks1) (checks_of_file 2 checks2)
  |> CategoryFileMap.to_rev_seq
  |> Seq.concat_map (fun ((category, _), checks) ->
      let groups = RangeGrouping.group match_range ~range:(fun (_, (c : Check.t)) -> c.range) checks in
      (* Preserve the original ordering of ties in the final report. *)
      let groups =
        match match_range with
          | `Direct -> List.rev groups
          | `Overlap -> groups
      in
      Seq.map (to_conflict category) (List.to_seq groups))
  |> List.of_seq
  |> List.sort Conflict.(fun a b -> Range.compare_overlap a.range b.range)

exception Invalid_coverage of string

(** A missing ordinary PO can only be classified after aligning both reports. *)
let missing_status_lookup (report : ChecksFile.Prepared.t) =
  match report.coverage with
  | None -> None
  | Some coverage ->
    let lookup = Coverage.lookup `Overlap coverage in
    let missing_status category range =
      match lookup range with
      | Coverage.Live -> `Live
      | Unreachable -> `Unreached
      | NotCovered ->
        let msg = Format.asprintf "%s: missing coverage at %a for %s"
            report.name Range.pp range (Category.to_string category) in
        raise (Invalid_coverage msg)
    in
    Some missing_status

let compare_prepared match_range report1 report2 =
  let lookup1 = missing_status_lookup report1 in
  let lookup2 = missing_status_lookup report2 in
  let conflicts = compare ?lookup1 ?lookup2 match_range report1.checks report2.checks in

  (* Duplicate coverage records are logged during extraction and collapse in
     ChecksSet. Keep the no-loss assertion for ordinary checks. *)
  let count_ordinary acc (check : Check.t) =
    if Category.is_coverage check.category then acc else acc + 1
  in
  let count_compared acc (conflict : Conflict.t) =
    if Category.is_coverage conflict.category then acc
    else acc + Conflict.ChecksSet.cardinal conflict.from_po1 + Conflict.ChecksSet.cardinal conflict.from_po2
  in
  let input_count =
    List.fold_left count_ordinary 0 report1.checks + List.fold_left count_ordinary 0 report2.checks
  in
  assert (List.fold_left count_compared 0 conflicts = input_count);
  conflicts

(** Both CLIs report preparation and comparison failures in the same way. *)
let compare_reports ~collect_coverage ~match_range ~categories report1 report2 =
  let prepare report = ChecksFile.prepare ~collect_coverage report categories in
  let ( let* ) = Result.bind in
  let* prepared1 = prepare report1 in
  let* prepared2 = prepare report2 in
  try Ok (compare_prepared match_range prepared1 prepared2)
  with Invalid_coverage msg -> Error msg
