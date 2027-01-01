///|
/// Bounded-depth base-65536 fractional OrderKey used strictly at leaf-block
/// granularity.
///
/// Every live leaf key satisfies `digit_len() <= MAX_KEY_DIGITS` (192 bits).
/// Keys are purely internal physical ordering labels; rebalancing leaf keys
/// never changes any entry's `NodeId` or `NodeRev`.

///|
const ORDER_KEY_BASE : Int32 = 65536

///|
const MAX_KEY_DIGITS : Int32 = 12

///|
priv struct OrderKey {
  digits : FixedArray[Int32]
}

///|
fn OrderKey::from_digits(digits : FixedArray[Int32]) -> OrderKey {
  let mut end = digits.length()
  while end > 1 && digits[end - 1] == 0 {
    end -= 1
  }
  if end == digits.length() {
    { digits, }
  } else {
    let trimmed = FixedArray::make(end, 0)
    for i in 0..<end {
      trimmed[i] = digits[i]
    }
    { digits: trimmed, }
  }
}

///|
fn OrderKey::from_u32(value : UInt32) -> OrderKey {
  let hi = (value >> 16).reinterpret_as_int()
  let lo = (value & 0xFFFFU).reinterpret_as_int()
  if lo == 0 {
    { digits: FixedArray::make(1, hi), }
  } else {
    let digits = FixedArray::make(2, 0)
    digits[0] = hi
    digits[1] = lo
    { digits, }
  }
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
  let min_len = if la < lb { la } else { lb }
  for i in 0..<min_len {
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
fn generate_spaced_keys(count : Int32) -> Array[OrderKey] {
  let out : Array[OrderKey] = Array(capacity=count)
  if count <= 0 {
    return out
  }
  let max_space : Int64 = 0xFFFF_FFF0L
  let raw_step : Int64 = max_space / (count.to_int64() + 1L)
  let step = if raw_step >= 1L { raw_step } else { 1L }
  for i in 0..<count {
    let value = (i.to_int64() + 1L) * step
    out.push(OrderKey::from_u32(value.to_uint()))
  }
  out
}

///|
/// Allocate a key strictly between optional `left` and optional `right`.
/// Precondition: when both bounds are `Some`, `left < right`.
fn OrderKey::between(left : OrderKey?, right : OrderKey?) -> OrderKey {
  let out : Array[Int32] = []
  let l_digits = match left {
    Some(k) => k.digits
    None => FixedArray::make(0, 0)
  }
  let l_len = l_digits.length()
  match right {
    None => {
      let mut i = 0
      for ;; {
        let li = if i < l_len { l_digits[i] } else { 0 }
        if li < ORDER_KEY_BASE - 1 {
          out.push(li + (ORDER_KEY_BASE - li) / 2)
          break
        } else {
          out.push(ORDER_KEY_BASE - 1)
          i += 1
        }
      }
    }
    Some(rk) => {
      let r_digits = rk.digits
      let r_len = r_digits.length()
      let mut i = 0
      let mut freed = false
      for ;; {
        let li = if i < l_len { l_digits[i] } else { 0 }
        if freed {
          if li < ORDER_KEY_BASE - 1 {
            out.push(li + (ORDER_KEY_BASE - li) / 2)
            break
          } else {
            out.push(ORDER_KEY_BASE - 1)
            i += 1
          }
        } else {
          let ri = if i < r_len { r_digits[i] } else { 0 }
          if li == ri {
            out.push(li)
            i += 1
          } else if ri - li >= 2 {
            out.push(li + (ri - li) / 2)
            break
          } else {
            out.push(li)
            freed = true
            i += 1
          }
        }
      }
    }
  }
  let arr = FixedArray::make(out.length(), 0)
  for i in 0..<out.length() {
    arr[i] = out[i]
  }
  OrderKey::from_digits(arr)
}

///|
fn digits_ge_int(digits : FixedArray[Int32], min_val : Int32) -> Bool {
  for i in 0..<MAX_KEY_DIGITS {
    if digits[i] > 0 {
      return true
    }
  }
  digits[MAX_KEY_DIGITS] >= min_val
}

///|
/// Space `count` strictly increasing keys evenly in `(left, right)`, each with
/// `digit_len() <= MAX_KEY_DIGITS` and adjacent gap >= `min_step` at depth
/// `MAX_KEY_DIGITS`. Returns `None` if the open interval lacks sufficient room.
fn OrderKey::space_evenly_bounded(
  left : OrderKey?,
  right : OrderKey?,
  count : Int32,
  min_step~ : Int32 = 4,
) -> Array[OrderKey]? {
  if count <= 0 {
    return Some([])
  }
  match left {
    Some(lk) => if lk.digit_len() > MAX_KEY_DIGITS { return None }
    None => ()
  }
  match right {
    Some(rk) => if rk.digit_len() > MAX_KEY_DIGITS { return None }
    None => ()
  }
  let width = MAX_KEY_DIGITS + 1
  let l_buf = FixedArray::make(width, 0)
  match left {
    Some(lk) =>
      for i in 0..<lk.digits.length() {
        l_buf[i + 1] = lk.digits[i]
      }
    None => ()
  }
  let r_buf = FixedArray::make(width, 0)
  match right {
    Some(rk) =>
      for i in 0..<rk.digits.length() {
        r_buf[i + 1] = rk.digits[i]
      }
    None => r_buf[0] = 1
  }
  let diff = FixedArray::make(width, 0)
  let mut borrow = 0
  for i = width - 1; i >= 0; i = i - 1 {
    let mut v = r_buf[i] - l_buf[i] - borrow
    if v < 0 {
      v += ORDER_KEY_BASE
      borrow = 1
    } else {
      borrow = 0
    }
    diff[i] = v
  }
  if borrow != 0 {
    return None
  }
  let denom = (count + 1).to_uint64()
  let step = FixedArray::make(width, 0)
  let mut rem : UInt64 = 0UL
  for i in 0..<width {
    let cur = (rem << 16) + diff[i].to_uint64()
    step[i] = (cur / denom).to_int()
    rem = cur % denom
  }
  let req = if min_step >= 1 { min_step } else { 1 }
  if !digits_ge_int(step, req) {
    return None
  }
  let acc = FixedArray::make(width, 0)
  for i in 0..<width {
    acc[i] = l_buf[i]
  }
  let out : Array[OrderKey] = Array(capacity=count)
  for _ in 0..<count {
    let mut carry = 0
    for i = width - 1; i >= 0; i = i - 1 {
      let sum = acc[i] + step[i] + carry
      if sum >= ORDER_KEY_BASE {
        acc[i] = sum - ORDER_KEY_BASE
        carry = 1
      } else {
        acc[i] = sum
        carry = 0
      }
    }
    let digits = FixedArray::make(MAX_KEY_DIGITS, 0)
    for i in 0..<MAX_KEY_DIGITS {
      digits[i] = acc[i + 1]
    }
    out.push(OrderKey::from_digits(digits))
  }
  Some(out)
}
