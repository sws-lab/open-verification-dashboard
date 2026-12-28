type t = [
  | `Safe
  | `Warning
  | `Error
  | `Live
  | `Unreached
]
[@@deriving show, yojson]

(** Join two analyzers status in an optimistic way. *)
val meet : t -> t -> t

(** Join two analyzers status in a pessimistic way. *)
val join : t -> t -> t


module Reachable:
sig
  type t = [
    | `Safe
    | `Warning
    | `Error
  ]
  [@@deriving show, yojson, ord]

  (** Join two analyzers status in a pessimistic way. *)
  val join : t -> t -> t
end


val of_reachable : Reachable.t -> t
