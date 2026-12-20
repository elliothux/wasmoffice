///|
pub struct RecoveryCursor {
  priv mut sequence : Int32
}

///|
pub fn RecoveryCursor::new() -> RecoveryCursor {
  { sequence: 0, }
}

///|
#derive(@json.FromJson)
priv struct RecoveryStep {
  sequence : RequestInt
  revision : RequestInt
}

///|
pub fn RecoveryCursor::step(
  self : RecoveryCursor,
  operation : String,
  input : Json,
  revision : Int32,
) -> Json raise @failure.Failure {
  if operation != "recoveryPoint" {
    let step : RecoveryStep = request(input)
    guard self.sequence < 0x7fffffff &&
      step.sequence.value == self.sequence + 1 &&
      step.revision.value == revision else {
      @failure.reject(
        "stale-revision", "Recovery sequence or revision does not match",
      )
    }
    if operation == "recoveryAdvance" {
      self.sequence = step.sequence.value
    }
  }
  { "sequence": self.sequence, "revision": revision }
}

///|
pub fn is_recovery_step(operation : String) -> Bool {
  operation == "recoveryPoint" ||
  operation == "recoveryCheck" ||
  operation == "recoveryAdvance"
}
