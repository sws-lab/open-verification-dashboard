open Ovd_checks
open Coverage

let check ?(file = "main.c") ?(line = 4) ?(span = 0) first last title =
  Printf.sprintf
    {|{"kind":"safe","title":"%s","messages":"",
       "range":{"start":{"file":"%s","line":%d,"column":%d},
                "end":{"file":"%s","line":%d,"column":%d}}}|}
    title file line first file (line + span) last
  |> Yojson.Safe.from_string |> Check.t_of_yojson

let prepare ?collect_coverage ?(categories = []) checks =
  let buffer = Buffer.create 128 in
  let err = Format.formatter_of_buffer buffer in
  let report = ChecksFile.{ name = "test"; time = 0.; checks } in
  let result = ChecksFile.prepare ~err ?collect_coverage report categories in
  Format.pp_print_flush err ();
  result, Buffer.contents buffer

let prepared ?collect_coverage ?categories checks =
  let result, _ = prepare ?collect_coverage ?categories checks in
  Result.get_ok result

let () =
  let ordinary = check 3 5 "Division by zero" in
  let statement = check 1 12 "Executable" in
  let expression = check 3 5 "Reachable" in
  let other = check ~file:"other.c" 3 5 "Executable" in
  let checks = [expression; ordinary; statement; other; check 3 5 "Executable"] in
  let report = prepared ~collect_coverage:true checks in
  let coverage = Option.get report.coverage in
  assert (report.checks = [ordinary]);
  assert (Ranges.elements coverage.reachable = [expression.range]);
  assert (Ranges.elements coverage.executable = [statement.range; expression.range; other.range]);
  assert (lookup `Overlap coverage statement.range = Live);
  assert (lookup `Direct coverage statement.range = Unreachable);
  assert (lookup `Direct coverage ordinary.range = Live);
  assert (lookup `Overlap coverage (check 7 9 "Executable").range = Unreachable);
  assert (lookup `Overlap coverage other.range = Unreachable);
  assert (lookup `Overlap coverage (check 20 21 "Executable").range = NotCovered);
  let filtered = prepared ~collect_coverage:true ~categories:[Category.AssertionFailure] checks in
  assert (filtered.checks = [] && filtered.coverage = report.coverage);
  assert ((prepared [ordinary]).coverage = None);
  assert (Result.is_error (fst (prepare ~collect_coverage:true [ordinary])));
  assert (Result.is_error (fst (prepare ~collect_coverage:true [])))

let () =
  let r = check 3 5 "Reachable" in
  let expected = Format.asprintf
      "test: Reachable record at %a has no Executable record with the same range" Range.pp r.range in
  List.iter (fun coverage_cat ->
      let result, log = prepare ~collect_coverage:true (r :: coverage_cat) in
      assert (result = Error expected && log = ""))
    [ []; [check 1 12 "Executable"]; [check 3 6 "Executable"];
      [check 2 5 "Executable"]; [check ~file:"other.c" 3 5 "Executable"];
      [check 3 4 "Executable"; check 4 5 "Executable"] ]

let () =
  let e = check 1 5 "Executable" and r = check 1 5 "Reachable" in
  let result, log = prepare ~collect_coverage:true [e; r; e; r] in
  assert (Ranges.cardinal (Option.get (Result.get_ok result).coverage).reachable = 1);
  assert (log = Format.asprintf
    "test: duplicate Executable coverage record at %a@.test: duplicate Reachable coverage record at %a@."
    Range.pp e.range Range.pp r.range)

let () =
  (* Keep overlapping points distinct until comparison. *)
  let a = check 1 5 "Executable" in
  let b = check ~span:1 4 2 "Executable" in
  let c = check ~line:5 1 6 "Executable" in
  let coverage = Option.get (prepared ~collect_coverage:true [c; a; b]).coverage in
  assert (Ranges.elements coverage.executable = [a.range; b.range; c.range]);
  assert (lookup `Overlap coverage (check ~line:5 4 5 "Executable").range = Unreachable);
  let ordinary (c : Check.t) = { c with category = Category.DivisionByZero } in
  let verify mode compare expected =
    let conflicts = compare [ordinary a; ordinary c] [ordinary b] in
    let ranges = List.map (fun (c : Ovd_comparison.Conflict.t) -> c.range) conflicts in
    assert (List.length ranges = expected);
    assert (Ranges.equal (Ranges.of_list ranges) (group mode coverage.executable))
  in
  verify `Direct Ovd_comparison.DirectComparison.compare 3;
  verify `Overlap Ovd_comparison.OverlapComparison.compare 1

let () =
  let ordinary = check 1 5 "Division by zero" in
  let reachable = check 7 9 "Reachable" in
  let checks = [reachable; ordinary; reachable; check 1 5 "Executable"] in
  let result, log = prepare checks in
  let disabled = Result.get_ok result in
  assert (disabled.coverage = None && log = "" && disabled.checks = [ordinary]);
  let filtered = prepared ~categories:[Category.AssertionFailure] checks in
  assert (filtered.checks = []);
  assert (Result.is_error (fst (prepare ~collect_coverage:true ~categories:[Category.AssertionFailure] checks)))

let () =
  let open Ovd_comparison in
  let executable = check 1 5 "Executable" and reachable = check 1 5 "Reachable" in
  let live = [executable; reachable] and unreachable = [executable] in
  let safe = check 1 5 "Division by zero" in
  let error = {safe with status = `Error} in
  let compare ~collect_coverage ?(match_range = `Direct) left right =
    let report name checks = ChecksFile.{ name; time = 0.; checks } in
    Comparison.compare_reports ~collect_coverage ~match_range ~categories:[]
      (report "left" left) (report "right" right)
  in
  let expect result status =
    match result with
    | Ok [conflict] -> assert (conflict.Conflict.status_po1 = status)
    | _ -> assert false
  in
  (* The other analyzer supplies the PO even when this analyzer has no checks. *)
  let witness = safe :: live in
  expect (compare ~collect_coverage:true live witness) `Live;
  expect (compare ~collect_coverage:true unreachable witness) `Unreached;
  List.iter (fun (checks, status) ->
      expect (compare ~collect_coverage:true (checks @ live) witness) status;
      assert (Result.is_error (compare ~collect_coverage:true (checks @ unreachable) witness)))
    [ [safe], `Safe; [error], `Error; [safe; error], `Warning;
      [{safe with status = `Warning}], `Warning ];
  expect (compare ~collect_coverage:false live witness) `Unreached;
  expect (compare ~collect_coverage:false [] [safe]) `Unreached;
  let expect_kind ~collect_coverage left right expected =
    List.iter (fun (first, second) ->
        match compare ~collect_coverage first second with
        | Ok [conflict] -> assert (conflict.kind = expected)
        | _ -> assert false)
      [left, right; right, left]
  in
  List.iter (fun check ->
      let checked = check :: live in
      expect_kind ~collect_coverage:false checked unreachable CoverageDisagreement;
      expect_kind ~collect_coverage:true checked unreachable CoverageContradiction;
      expect_kind ~collect_coverage:false checked live CoverageDisagreement;
      expect_kind ~collect_coverage:true checked live CheckAsymmetry)
    [error; {safe with status = `Warning}];
  expect_kind ~collect_coverage:true witness unreachable CoverageDisagreement;
  expect_kind ~collect_coverage:true witness live CheckAsymmetry;
  let elsewhere = [check 7 9 "Executable"] in
  assert (Result.is_error (compare ~collect_coverage:true witness elsewhere));
  List.iter (fun coverage_checks ->
      let result, _ = prepare ~collect_coverage:true ~categories:[Category.AssertionFailure] (safe :: coverage_checks) in
      assert (Result.is_error result))
    [unreachable; elsewhere];
  (* Coverage categories can span a whole line even in direct comparisons. *)
  let line = [check 0 7 "Executable"; check 0 7 "Reachable"] in
  let left = safe :: line in
  expect (compare ~collect_coverage:true ~match_range:`Direct left left) `Safe;
  expect (compare ~collect_coverage:true ~match_range:`Direct line witness) `Live;
  expect (compare ~collect_coverage:true ~match_range:`Overlap line witness) `Live;
  (* Only the comparison mode determines whether overlapping POs are grouped. *)
  let shifted = check 2 6 "Division by zero" in
  let right = shifted :: line in
  let direct = Result.get_ok (compare ~collect_coverage:true ~match_range:`Direct left right) in
  let statuses (c : Conflict.t) = c.range, c.status_po1, c.status_po2 in
  let rows = List.map statuses direct in
  assert (List.length rows = 2);
  assert (List.mem (safe.range, `Safe, `Live) rows);
  assert (List.mem (shifted.range, `Live, `Safe) rows);
  let overlap = Result.get_ok (compare ~collect_coverage:true ~match_range:`Overlap left right) in
  assert (List.map statuses overlap = [Range.union safe.range shifted.range, `Safe, `Safe])

let () =
  let open Ovd_comparison in
  let open Yojson.Safe.Util in
  let executable = check 1 5 "Executable" in
  (* Presence determines the comparison status regardless of the input kind. *)
  let reachable = { (check 1 5 "Reachable") with status = `Warning } in
  let ordinary = check 1 5 "Division by zero" in
  let line = [check 0 7 "Executable"; check 0 7 "Reachable"] in
  (* Include the original coverage checks at the library boundary. *)
  let include_coverage checks =
    let report = prepared ~collect_coverage:true checks in
    {report with checks}
  in
  let left = include_coverage [executable; executable; reachable; ordinary] in
  let right = include_coverage line in
  let direct = Comparison.compare_prepared `Direct left right in
  let coverage, safety =
    List.partition (fun (c : Conflict.t) -> Category.is_coverage c.category) direct
  in
  (* Overlapping coverage makes the missing ordinary PO Live, but direct
     comparison still distinguishes the two ranges for each coverage category. *)
  assert (List.map (fun (c : Conflict.t) -> c.status_po2) safety = [`Live]);
  assert (List.length coverage = 4);
  List.iter (fun (c : Conflict.t) ->
      assert (c.kind = CoverageDisagreement);
      assert (Conflict.ChecksSet.cardinal c.from_po1 + Conflict.ChecksSet.cardinal c.from_po2 = 1))
    coverage;
  let report conflicts =
    let result = Report.create "left" "right" in
    List.iter (Report.add_conflict result) conflicts;
    Report.yojson_of_t result
  in
  let mixed = report direct and only = report coverage in
  assert (List.length (member "conflicts" mixed |> member "main.c" |> to_list) = 5);
  assert (member "global_result" mixed = member "global_result" (report safety));
  assert (member "global_result" only = member "global_result" (report []));
  let matrix result title =
    member "category_results" result |> member title |> member "joint_matrix"
  in
  let expected = JointMatrix.create () in
  JointMatrix.add expected `Safe `Unreached;
  JointMatrix.add expected `Unreached `Safe;
  let overlap = report (Comparison.compare_prepared `Overlap left right) in
  let matched = JointMatrix.create () in
  JointMatrix.add matched `Safe `Safe;
  List.iter (fun title ->
      assert (matrix mixed title = JointMatrix.yojson_of_t expected);
      assert (matrix only title = matrix mixed title);
      assert (matrix overlap title = JointMatrix.yojson_of_t matched))
    ["Executable"; "Reachable"]

let () =
  let open Ovd_comparison in
  assert (Status.yojson_of_t `Live = `String "live");
  assert (Status.meet `Safe `Error = `Live);
  assert (Status.join `Safe `Error = `Warning);
  assert (CrossStatus.of_statuses `Live `Live = PositiveAgreement);
  List.iter (fun status ->
      let lower, upper = if status = `Unreached then status, `Live else `Live, status in
      assert (Status.meet `Live status = lower);
      assert (Status.meet status `Live = lower);
      assert (Status.join `Live status = upper);
      assert (Status.join status `Live = upper))
    [`Unreached; `Safe; `Error; `Warning];
  let matrix = JointMatrix.create () in
  JointMatrix.add matrix `Live `Live;
  assert (JointMatrix.optimistic_status matrix = Some `Live);
  assert (JointMatrix.pessimistic_status matrix = Some `Live)

let () =
  (* Summaries can still read reports produced before Live was introduced. *)
  let open Ovd_comparison in
  let old = Yojson.Safe.from_string "[[0,0,0,0],[0,0,0,0],[0,0,1,0],[0,0,0,0]]" in
  let expected = JointMatrix.create () in
  JointMatrix.add expected `Safe `Safe;
  assert (JointMatrix.t_of_yojson old = expected)

let () =
  let open Ovd_comparison in
  let open CrossStatus in
  let verify left right expected =
    assert (of_statuses left right = expected);
    assert (of_statuses right left = expected);
    let json = yojson_of_t expected in
    assert (json = `String (show expected));
    assert (t_of_yojson json = expected)
  in
  verify `Safe `Unreached CoverageDisagreement;
  List.iter (fun status -> verify status `Unreached CoverageContradiction)
    [`Error; `Warning; `Live];
  List.iter (fun status -> verify status `Live CheckAsymmetry)
    [`Safe; `Error; `Warning];
  let asymmetric = JointMatrix.create () and agreed = JointMatrix.create () in
  JointMatrix.add asymmetric `Safe `Live;
  JointMatrix.add asymmetric `Live `Safe;
  JointMatrix.add agreed `Safe `Safe;
  assert (JointMatrix.alignment asymmetric = Some 0.);
  assert (JointMatrix.joint_selectivity asymmetric = None);
  assert (JointMatrix.alignment (JointMatrix.merge asymmetric agreed) = Some (1. /. 3.))
