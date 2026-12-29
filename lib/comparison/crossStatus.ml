open Ovd_common
open Ovd_checks

type t =
  | PositiveAgreement
  | NegativeAgreement
  | CoverageDisagreement
  | CoverageContradiction
  | CheckAsymmetry
  | PrecisionAsymmetry
  | Contradiction
[@@deriving show { with_path = false }, yojson]

let t_of_yojson = OvdYojson.string_t_of_yojson t_of_yojson "CrossStatus"
let yojson_of_t = OvdYojson.string_yojson_of_t yojson_of_t

let of_statuses (status1: Status.t) (status2: Status.t) =
  (* Table 1 from ECOOP 2026 paper + extension. *)
  match status1, status2 with
  | `Live, `Live
  | `Unreached, `Unreached
  | `Safe, `Safe -> PositiveAgreement
  | `Warning, `Warning
  | `Error, `Error -> NegativeAgreement
  | `Unreached, `Safe
  | `Safe, `Unreached -> CoverageDisagreement
  | `Unreached, _
  | _, `Unreached -> CoverageContradiction
  | `Live, _ | _, `Live -> CheckAsymmetry
  | `Warning, (`Safe | `Error)
  | (`Safe | `Error), `Warning -> PrecisionAsymmetry
  | `Safe, `Error
  | `Error, `Safe -> Contradiction
