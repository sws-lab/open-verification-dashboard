open Ovd_checks
open Coverage

let check ?(file = "main.c") ?(line = 4) ?(span = 0) first last title =
  Printf.sprintf
    {|{"kind":"safe","title":"%s","messages":"",
       "range":{"start":{"file":"%s","line":%d,"column":%d},
                "end":{"file":"%s","line":%d,"column":%d}}}|}
    title file line first file (line + span) last
  |> Yojson.Safe.from_string |> Check.t_of_yojson

let prepare ?collect_coverage ?(categories = []) match_range checks =
  let buffer = Buffer.create 128 in
  let err = Format.formatter_of_buffer buffer in
  let report = ChecksFile.{ name = "test"; time = 0.; checks } in
  let prepared = ChecksFile.prepare ?collect_coverage ~err ~match_range report categories in
  Format.pp_print_flush err ();
  prepared, Buffer.contents buffer

let () =
  let ordinary = check 3 5 "Division by zero" in
  let statement = check 1 12 "Executable" in
  let expression = check 3 5 "Reachable" in
  let other = check ~file:"other.c" 3 5 "Executable" in
  let checks = [expression; ordinary; statement; other] in
  let prepared, log = prepare `Overlap checks in
  let coverage = Option.get prepared.coverage in
  assert (log = "" && prepared.checks = [ordinary]);
  assert (lookup coverage ordinary.range = Live);
  assert (lookup coverage (check 7 9 "Executable").range = Unreachable);
  assert (lookup coverage other.range = Unreachable);
  assert (lookup coverage (check 20 21 "Executable").range = NotCovered);
  let filtered, _ = prepare ~categories:[Category.AssertionFailure] `Overlap checks in
  assert (filtered.checks = [] && filtered.coverage = prepared.coverage);
  let direct, log = prepare `Direct checks in
  let exact = Option.get direct.coverage in
  assert (lookup exact ordinary.range = InternalConflict);
  assert (lookup exact statement.range = Unreachable);
  assert (log <> "");
  assert ((fst (prepare `Overlap [ordinary])).coverage = None);
  assert ((fst (prepare `Overlap [])).coverage = None)

let () =
  (* Transitive overlap, including a multiline range, independent of input order. *)
  let a = check 1 5 "Executable" in
  let b = check ~span:1 4 2 "Executable" in
  let c = check ~line:5 1 6 "Executable" in
  let prepared, log = prepare `Overlap [c; a; b] in
  let coverage = Option.get prepared.coverage in
  assert (log = "");
  assert (Ranges.elements coverage.executable = [Range.union a.range c.range]);
  assert (lookup coverage (check ~line:5 4 5 "Executable").range = Unreachable);
  let direct, _ = prepare `Direct [c; a; b] in
  assert (Ranges.cardinal (Option.get direct.coverage).executable = 3)

let () =
  let e = check 1 5 "Executable" and r = check 1 5 "Reachable" in
  List.iter (fun mode ->
      let prepared, log = prepare mode [e; r; e; r] in
      assert (lookup (Option.get prepared.coverage) e.range = Live);
      assert (log = Format.asprintf
        "test: duplicate Executable coverage record at %a@.test: duplicate Reachable coverage record at %a@."
        Range.pp e.range Range.pp r.range);
      let broken, log = prepare mode [r] in
      assert (lookup (Option.get broken.coverage) r.range = InternalConflict);
      assert (log = Format.asprintf
        "test: coverage conflict at %a (Reachable without Executable)@." Range.pp r.range))
    [`Direct; `Overlap]

let () =
  (* A range from the second analyzer bridges two disjoint ranges from the
     first. The same locations must form the same groups for coverage. *)
  let a = check 1 4 "Executable" and b = check 7 9 "Executable" in
  let bridge = check 3 8 "Executable" in
  let ordinary (c : Check.t) = { c with category = Category.DivisionByZero } in
  let verify mode compare expected =
    let prepared, _ = prepare mode [a; b; bridge; a] in
    let coverage = Option.get prepared.coverage in
    let conflicts = compare [ordinary a; ordinary b] [ordinary bridge; ordinary a] in
    let ranges = List.map (fun (c : Ovd_comparison.Conflict.t) -> c.range) conflicts in
    assert (List.length ranges = expected);
    assert (Ranges.equal (Ranges.of_list ranges) coverage.executable)
  in
  verify `Direct Ovd_comparison.DirectComparison.compare 3;
  verify `Overlap Ovd_comparison.OverlapComparison.compare 1

let () =
  let ordinary = check 1 5 "Division by zero" in
  let marker = check 7 9 "Reachable" in
  let checks = [marker; ordinary; marker; check 1 5 "Executable"] in
  List.iter (fun mode ->
      let enabled, log = prepare mode checks in
      assert (enabled.coverage <> None && log <> "");
      let disabled, log = prepare ~collect_coverage:false mode checks in
      assert (disabled.coverage = None && log = "");
      assert (disabled.checks = [ordinary] && disabled.checks = enabled.checks);
      let filtered, log = prepare ~collect_coverage:false
          ~categories:[Category.AssertionFailure] mode checks in
      assert (filtered.checks = [] && log = ""))
    [`Direct; `Overlap]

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
      assert (Status.join status `Live = upper);
      assert (CrossStatus.of_statuses `Live status = CoverageDisagreement);
      assert (CrossStatus.of_statuses status `Live = CoverageDisagreement))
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
