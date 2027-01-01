///|
/// Bounded-depth fractional `OrderKey` (base-65536) and persistent B-tree `IdRunMap`
/// backing `AxisTree` reverse lookup (`axis_id -> (run_start_id, run_len, order_key)`).

///|
const ORDER_KEY_BASE : Int32 = 65536

///|
const ORDER_KEY_BASE_I64 : Int64 = 65536L

///|
const MAX_ORDER_KEY_DIGITS : Int32 = 12

///|
priv struct OrderKey {
  digits : ReadOnlyArray[Int32]
}

///|
fn[T] roa_to_array(src : ReadOnlyArray[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=src.length())
  for item in src {
    out.push(item)
  }
  out
}

///|
fn OrderKey::from_array(raw : Array[Int32]) -> OrderKey {
  let mut end = raw.length()
  while end > 1 && raw[end - 1] == 0 {
    end -= 1
  }
  if end == raw.length() {
    OrderKey::{ digits: ReadOnlyArray::from_array(raw), }
  } else {
    let trimmed : Array[Int32] = Array(capacity=end)
    for i in 0..<end {
      trimmed.push(raw[i])
    }
    OrderKey::{ digits: ReadOnlyArray::from_array(trimmed), }
  }
}

///|
fn OrderKey::midpoint() -> OrderKey {
  OrderKey::{ digits: ReadOnlyArray::from_array([ORDER_KEY_BASE / 2]), }
}

///|
fn OrderKey::digit_len(self : OrderKey) -> Int32 {
  self.digits.length()
}

///|
fn OrderKey::compare(self : OrderKey, other : OrderKey) -> Int32 {
  let a = self.digits
  let b = other.digits
  let la = a.length()
  let lb = b.length()
  let min_l = if la < lb { la } else { lb }
  for i in 0..<min_l {
    if a[i] < b[i] {
      return -1
    } else if a[i] > b[i] {
      return 1
    }
  }
  if la < lb {
    -1
  } else if la > lb {
    1
  } else {
    0
  }
}

///|
fn key_digit_at(k : OrderKey?, pos : Int32) -> Int32 {
  match k {
    None => 0
    Some(ok) => if pos < ok.digits.length() { ok.digits[pos] } else { 0 }
  }
}

///|
fn key_has_nonzero_after(k : OrderKey?, pos : Int32) -> Bool {
  match k {
    None => false
    Some(ok) => {
      for i in (pos + 1)..<ok.digits.length() {
        if ok.digits[i] != 0 {
          return true
        }
      }
      false
    }
  }
}

///|
/// Generate `count` strictly ascending `OrderKey`s strictly between `left` (conceptual 0
/// when `None`) and `right` (conceptual 1 when `None`), each with length `<= MAX_ORDER_KEY_DIGITS`.
/// Returns `None` if no valid spacing exists within the depth cap without expanding the window.
fn space_order_keys(
  left : OrderKey?,
  right : OrderKey?,
  count : Int32,
) -> Array[OrderKey]? {
  if count <= 0 {
    return Some([])
  }
  let prefix : Array[Int32] = []
  let mut d = 0
  let mut right_opt = right
  while d < MAX_ORDER_KEY_DIGITS {
    let li = key_digit_at(left, d)
    match right_opt {
      None =>
        if li == ORDER_KEY_BASE - 1 {
          prefix.push(ORDER_KEY_BASE - 1)
          d += 1
        } else {
          break
        }
      Some(_) => {
        let ri = key_digit_at(right_opt, d)
        if li == ri {
          prefix.push(li)
          d += 1
        } else if ri - li == 1 && !key_has_nonzero_after(right_opt, d) {
          // Every key strictly between (..., li, left_tail) and (..., li+1, 0...)
          // shares prefix (..., li) with conceptual upper bound 1.0 at d+1.
          prefix.push(li)
          d += 1
          right_opt = None
        } else {
          break
        }
      }
    }
  }
  if d >= MAX_ORDER_KEY_DIGITS {
    return None
  }
  let max_width = (MAX_ORDER_KEY_DIGITS - d).min(3)
  for width in 1..<=max_width {
    let mut lv = 0L
    let mut rv = 0L
    for j in 0..<width {
      let pos = d + j
      lv = lv * ORDER_KEY_BASE_I64 + key_digit_at(left, pos).to_int64()
      let r_digit = match right_opt {
        None => if j == 0 { ORDER_KEY_BASE_I64 } else { 0L }
        Some(_) => key_digit_at(right_opt, pos).to_int64()
      }
      rv = rv * ORDER_KEY_BASE_I64 + r_digit
    }
    let lo = lv + 1L
    let hi = rv - 1L
    if hi < lo {
      continue
    }
    let avail = hi - lo + 1L
    let count64 = count.to_int64()
    if avail >= count64 {
      let step = (avail + 1L) / (count64 + 1L)
      let out : Array[OrderKey] = Array(capacity=count)
      for i in 0..<count {
        let mut v = lo - 1L + (i.to_int64() + 1L) * step
        let tail_digits : Array[Int32] = Array(capacity=width)
        for _ in 0..<width {
          tail_digits.push((v % ORDER_KEY_BASE_I64).to_int())
          v = v / ORDER_KEY_BASE_I64
        }
        let full : Array[Int32] = Array(capacity=prefix.length() + width)
        for p in prefix {
          full.push(p)
        }
        for j = width - 1; j >= 0; j = j - 1 {
          full.push(tail_digits[j])
        }
        out.push(OrderKey::from_array(full))
      }
      return Some(out)
    }
  }
  None
}
