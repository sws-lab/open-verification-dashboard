(** Definition of the OCaml proof obligation type. This module provides
    functions to create and manipulate proof obligations. *)

open Ppx_yojson_conv_lib.Yojson_conv.Primitives

module Range = Range
module Category = Category
module StackTrace = StackTrace
module Check = Check

type t = {
  name : string; [@default ""]
  time : float;
  checks : Check.t list;
}
[@@deriving yojson, ord] [@@yojson.allow_extra_fields]

(** Reads a proof obligation from a file, parsing it as JSON. If the file is
    ["stdin"], it reads from standard input, one json object per line. Returns
    an option type, which is None if there was an error. *)
let of_file (file : string) =
  try
    let json =
      if file = "stdin" then
        Yojson.Safe.from_string
        @@ Option.value ~default:"" (In_channel.input_line stdin)
      else Yojson.Safe.from_file file
    in
    let po = t_of_yojson json in
    Some { po with name = Filename.basename @@ Filename.chop_extension file }
  with
  | Yojson.Json_error msg ->
      Format.eprintf "Error parsing JSON from file %s: %s\n" file msg;
      None
  | Ppx_yojson_conv_lib__Yojson_conv.Of_yojson_error (exn, json) -> (
      match exn with
      | Failure msg ->
          Format.eprintf
            "Error extracting proofObligation from file %s: %s\nJson: %s\n" file
            msg
            (Yojson.Safe.to_string json);
          None
      | _ -> raise exn)
  | Sys_error msg ->
      Format.eprintf "Error reading file %s: %s\n" file msg;
      None
  | Failure msg ->
      Format.eprintf "Error extracting proofObligation from file %s: %s\n" file
        msg;
      None

(** Category filters restrict only safety checks. *)
let filter_checks coverage_mode (checks : Check.t list) (filter_error_category : Category.t list) =
  let is_coverage (check : Check.t) = Category.is_coverage check.category in
  let selected =
    match filter_error_category with
    | [] -> fun _ -> true
    | _ ->
        let category_set =
          Hashtbl.of_seq
            (List.to_seq filter_error_category |> Seq.map (fun el -> (el, ())))
        in
        fun (check : Check.t) -> Hashtbl.mem category_set check.category
  in
  match coverage_mode with
  | `Only -> List.filter is_coverage checks
  | `Explicit when filter_error_category = [] -> checks
  | `Explicit -> List.filter (fun check -> is_coverage check || selected check) checks
  (* The distinction between Implicit and No is handled in ChecksFile.prepare *)
  | `Implicit | `No -> List.filter (fun check -> not (is_coverage check) && selected check) checks

module Prepared = struct
  type t = {
    name : string;
    checks : Check.t list;
    coverage : Coverage.t option;
  }
end

(** Validate that every safety check overlaps a reachable program point.
    Returns the first validation error, if any. *)
let validate_checks coverage (report : t) =
  let lookup = Coverage.lookup `Overlap coverage in
  let validate (check : Check.t) =
    let error reason = Some (Format.asprintf "%s: %s at %a for %s" report.name reason Range.pp check.range (Category.to_string check.category))
    in
    if Category.is_coverage check.category then
      None
    else
      match lookup check.range with
      | Live -> None
      | Unreachable -> error "check at unreachable location"
      | NotCovered -> error "missing corresponding reachability checks"
  in
  List.find_map validate report.checks

(** Validate coverage before selecting the checks to compare. *)
let prepare ?(err = Format.err_formatter) ?(coverage_mode : Coverage.mode = `No) (report : t) categories : (Prepared.t, string) result =
  let on_duplicate category range =
    Format.fprintf err "%s: duplicate %s coverage record at %a@."
      report.name (Category.to_string category) Range.pp range
  in
  let prepared coverage =
    let checks = filter_checks coverage_mode report.checks categories in
    Ok Prepared.{ name = report.name; checks; coverage }
  in
  match coverage_mode with
  | `No -> prepared None
  | `Implicit | `Explicit | `Only ->
    match Coverage.extract ~on_duplicate report.checks with
    | Error range ->
      Error (Format.asprintf "%s: Reachable record at %a has no Executable record with the same range" report.name Range.pp range)
    | Ok coverage when Coverage.is_empty coverage ->
      Error (report.name ^ ": missing coverage categories (omit --coverage for legacy reports)")
    | Ok coverage ->
      match validate_checks coverage report with
      | Some msg -> Error msg
      | None -> prepared (Some coverage)
