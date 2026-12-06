///|
fn formula_random(seed : Bytes?) -> @random.Rand? raise @failure.Failure {
  let seed = match seed {
    Some(_) => seed
    None => @env.rand(32)
  }
  guard seed is Some(seed) else { return None }
  guard seed.length() == 32 else {
    @failure.reject(
      "invalid-operation", "Formula random seed must contain 32 bytes",
    )
  }
  Some(@random.Rand::chacha8(seed~))
}

///|
fn Expression::contains_volatile(self : Expression) -> Bool {
  match self {
    Function("RAND" | "TODAY", _) => true
    Function(_, args) => args.any(arg => arg.contains_volatile())
    Unary(_, value) => value.contains_volatile()
    Binary(_, left, right) =>
      left.contains_volatile() || right.contains_volatile()
    _ => false
  }
}

///|
fn Calculation::volatile_values(
  self : Calculation,
  sheets : Array[Sheet],
) -> Map[(Int32, Address), (Value, String?)] raise @failure.Failure {
  let result = Map([])
  for (sheet, address), expression in self.expressions {
    guard expression.contains_volatile() else { continue }
    let key = (sheet, address)
    let value = match self.values.get(key) {
      Some(value) => value
      None => sheets[sheet].cells[address.name()].value
    }
    result[key] = (value, self.hyperlinks.get(key).bind(target => target))
  }
  result
}

///|
fn volatile_history_bytes(
  values : Map[(Int32, Address), (Value, String?)],
) -> Int64 raise @failure.Failure {
  values
  .iter()
  .fold(init=0L, (sum, item) => {
    sum +
    64 +
    2 *
    (
      item.0.1.name().length().to_int64() +
      item.1.0.display().length().to_int64() +
      item.1.1.map(target => target.length().to_int64()).unwrap_or(0)
    )
  })
}
