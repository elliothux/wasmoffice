///|
/// Handle-based cooperative cancellation token registry with collision guard.

///|
pub struct CancelRegistry {
  tokens : Map[Int32, @base.CancellationToken]
  mut next_id : Int32
}

///|
pub fn CancelRegistry::new() -> CancelRegistry {
  { tokens: Map([]), next_id: 1, }
}

///|
pub fn CancelRegistry::create(self : CancelRegistry) -> Int32 {
  let id = alloc_handle(self.tokens, { val: self.next_id, })
  if id <= 0 {
    return -1
  }
  self.next_id = if id == 2147483647 { 1 } else { id + 1 }
  self.tokens[id] = @base.CancellationToken::new()
  id
}

///|
pub fn CancelRegistry::trigger(
  self : CancelRegistry,
  id : Int32,
  reason : String,
) -> Int32 {
  match self.tokens.get(id) {
    Some(tok) => {
      tok.cancel(reason=if reason.is_empty() { "cancelled" } else { reason })
      1
    }
    None => 0
  }
}

///|
pub fn CancelRegistry::free(self : CancelRegistry, id : Int32) -> Int32 {
  if !self.tokens.contains(id) {
    return 0
  }
  self.tokens.remove(id)
  1
}

///|
pub fn CancelRegistry::resolve(
  self : CancelRegistry,
  id : Int32,
) -> Result[@base.CancellationToken, String] {
  if id == 0 {
    return Ok(@base.CancellationToken::new())
  }
  match self.tokens.get(id) {
    Some(tok) => Ok(tok)
    None => Err("unknown cancel token id: \{id}")
  }
}
