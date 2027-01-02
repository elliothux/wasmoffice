///|
/// Unified structured error shared across `wasmoffice/core` packages.
#derive(Debug, Eq)
pub(all) suberror CoreError {
  CandidateConflict(
    reason~ : String,
    target~ : NodeId?,
    expected_rev~ : NodeRev?,
    actual_rev~ : NodeRev?,
  )
  InvalidAnchor(reason~ : String, node~ : NodeId)
  InvalidTarget(reason~ : String)
  PermissionDenied(permission~ : Permission, detail~ : String)
  BudgetExceeded(kind~ : String, actual~ : Int32, limit~ : Int32)
  Cancelled(reason~ : String)
  ReplayMismatch(reason~ : String)
  ResourceViolation(reason~ : String, resource~ : ResourceId?)
  OutOfBounds(index~ : Int32, len~ : Int32)
  CorruptFormat(part~ : String, reason~ : String)
  UnsupportedConstruct(reason~ : String)
  ClosedSession(reason~ : String)
  VersionMismatch(expected~ : UInt64, actual~ : UInt64, reason~ : String)
  IoError(reason~ : String)
}
