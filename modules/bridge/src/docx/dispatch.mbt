///|
fn Context::dispatch(
  self : Context,
  request : Json,
) -> Json raise @failure.Failure {
  guard !self.closed else {
    @failure.reject("closed-session", "Context session is closed")
  }
  let command : @common.OperationRequest = @common.request(request)
  let operation = command.operation
  if @common.is_recovery_step(operation) {
    guard self.docx is Some(session) else {
      @failure.reject("session-required", "Open a document before recovery")
    }
    let point = self.recovery.step(
      operation,
      request,
      session.current_revision(),
    )
    return point
  }
  if self.docx is Some(session) &&
    request is { "trackingDate": String(date), .. } {
    session.tracking_clock(date)
  }
  if lifecycle_handlers.get(operation) is Some(handler) {
    return handler(self, request)
  }
  if session_handlers.get(operation) is Some(handler) {
    guard self.docx is Some(session) else {
      @failure.reject("invalid-operation", "Open a DOCX session first")
    }
    let value = handler(self, session, request) catch {
      @failure.Failure(..) as error => {
        if self.ranged is Some(ranged) {
          ranged.ranges.require_ranges()
        }
        raise error
      }
    }
    if self.ranged is Some(ranged) {
      ranged.ranges.clear()
    }
    return value
  }
  @failure.reject("invalid-operation", "Unknown foundation operation")
}
