///|
/// Exact two's-complement Kulisch superaccumulator covering the full IEEE-754
/// binary64 exponent range `[-1074, +1023]` with generous overflow headroom.
/// Uses 36 x `UInt64` limbs (2,304 bits; bit 0 = `2^-1074`), guaranteeing
/// associative, commutative, order-independent summation and a single
/// IEEE-754 round-to-nearest-even conversion at `finalize()`.

///|
pub const KULISCH_LIMBS : Int32 = 36

///|
/// Exact unrounded IEEE-754 `Double` superaccumulator.
pub struct Kulisch34 {
  limbs : FixedArray[UInt64]
  mut count : Int32
  mut nan_count : Int32
  mut pos_inf_count : Int32
  mut neg_inf_count : Int32
}

///|
/// Construct a zeroed `Kulisch34` superaccumulator.
pub fn Kulisch34::zero() -> Kulisch34 {
  Kulisch34::{
    limbs: FixedArray::make(KULISCH_LIMBS, 0UL),
    count: 0,
    nan_count: 0,
    pos_inf_count: 0,
    neg_inf_count: 0,
  }
}

///|
/// Reset this accumulator back to exact zero in place.
pub fn Kulisch34::reset(self : Kulisch34) -> Unit {
  for i in 0..<KULISCH_LIMBS {
    self.limbs[i] = 0UL
  }
  self.count = 0
  self.nan_count = 0
  self.pos_inf_count = 0
  self.neg_inf_count = 0
}

///|
/// Return a deep copy of this accumulator.
pub fn Kulisch34::clone(self : Kulisch34) -> Kulisch34 {
  let out = FixedArray::make(KULISCH_LIMBS, 0UL)
  for i in 0..<KULISCH_LIMBS {
    out[i] = self.limbs[i]
  }
  Kulisch34::{
    limbs: out,
    count: self.count,
    nan_count: self.nan_count,
    pos_inf_count: self.pos_inf_count,
    neg_inf_count: self.neg_inf_count,
  }
}

///|
/// Return the net count of accumulated numeric items.
pub fn Kulisch34::item_count(self : Kulisch34) -> Int32 {
  self.count
}

///|
/// Return whether this accumulator represents exact zero with no NaN/Inf terms.
pub fn Kulisch34::is_zero(self : Kulisch34) -> Bool {
  if self.nan_count > 0 || self.pos_inf_count > 0 || self.neg_inf_count > 0 {
    return false
  }
  for i in 0..<KULISCH_LIMBS {
    if self.limbs[i] != 0UL {
      return false
    }
  }
  true
}

///|
fn Kulisch34::add_mag_at(
  self : Kulisch34,
  idx : Int32,
  lo : UInt64,
  hi : UInt64,
) -> Unit {
  if idx >= KULISCH_LIMBS {
    return
  }
  let a0 = self.limbs[idx]
  let s0 = a0 + lo
  let mut carry : UInt64 = if s0 < a0 { 1UL } else { 0UL }
  self.limbs[idx] = s0
  if idx + 1 >= KULISCH_LIMBS {
    return
  }
  let a1 = self.limbs[idx + 1]
  let t1 = a1 + hi
  let c1a : UInt64 = if t1 < a1 { 1UL } else { 0UL }
  let s1 = t1 + carry
  let c1b : UInt64 = if s1 < t1 { 1UL } else { 0UL }
  self.limbs[idx + 1] = s1
  carry = c1a + c1b
  let mut k = idx + 2
  while carry != 0UL && k < KULISCH_LIMBS {
    let ak = self.limbs[k]
    let sk = ak + carry
    carry = if sk < ak { 1UL } else { 0UL }
    self.limbs[k] = sk
    k += 1
  }
}

///|
fn Kulisch34::sub_mag_at(
  self : Kulisch34,
  idx : Int32,
  lo : UInt64,
  hi : UInt64,
) -> Unit {
  if idx >= KULISCH_LIMBS {
    return
  }
  let a0 = self.limbs[idx]
  let d0 = a0 - lo
  let mut borrow : UInt64 = if a0 < lo { 1UL } else { 0UL }
  self.limbs[idx] = d0
  if idx + 1 >= KULISCH_LIMBS {
    return
  }
  let a1 = self.limbs[idx + 1]
  let t1 = a1 - hi
  let b1a : UInt64 = if a1 < hi { 1UL } else { 0UL }
  let d1 = t1 - borrow
  let b1b : UInt64 = if t1 < borrow { 1UL } else { 0UL }
  self.limbs[idx + 1] = d1
  borrow = b1a + b1b
  let mut k = idx + 2
  while borrow != 0UL && k < KULISCH_LIMBS {
    let ak = self.limbs[k]
    let dk = ak - borrow
    borrow = if ak < borrow { 1UL } else { 0UL }
    self.limbs[k] = dk
    k += 1
  }
}

///|
fn Kulisch34::accumulate_finite_or_special(
  self : Kulisch34,
  x : Double,
  negate : Bool,
) -> Unit {
  let delta : Int32 = if negate { -1 } else { 1 }
  self.count += delta
  let bits = x.reinterpret_as_uint64()
  let neg = bits >> 63 != 0UL
  let exp_raw = ((bits >> 52) & 0x7FFUL).to_int()
  let frac = bits & 0x000F_FFFF_FFFF_FFFFUL
  if exp_raw == 0x7FF {
    if frac != 0UL {
      self.nan_count += delta
    } else if neg {
      self.neg_inf_count += delta
    } else {
      self.pos_inf_count += delta
    }
    return
  }
  if exp_raw == 0 && frac == 0UL {
    return
  }
  let (mant, shift) = if exp_raw == 0 {
    (frac, 0)
  } else {
    (frac | 0x0010_0000_0000_0000UL, exp_raw - 1)
  }
  let idx = shift >> 6
  let bit = shift & 63
  let lo = mant << bit
  let hi = if bit == 0 { 0UL } else { mant >> (64 - bit) }
  let effective_neg = if negate { !neg } else { neg }
  if effective_neg {
    self.sub_mag_at(idx, lo, hi)
  } else {
    self.add_mag_at(idx, lo, hi)
  }
}

///|
/// Exactly add any IEEE-754 `Double` value into this accumulator.
pub fn Kulisch34::add(self : Kulisch34, x : Double) -> Unit {
  self.accumulate_finite_or_special(x, false)
}

///|
/// Exact inverse subtraction of `x` from this accumulator.
pub fn Kulisch34::sub(self : Kulisch34, x : Double) -> Unit {
  self.accumulate_finite_or_special(x, true)
}

///|
/// Add another unrounded `Kulisch34` accumulator into `self` in place.
pub fn Kulisch34::add_inplace(self : Kulisch34, other : Kulisch34) -> Unit {
  self.count += other.count
  self.nan_count += other.nan_count
  self.pos_inf_count += other.pos_inf_count
  self.neg_inf_count += other.neg_inf_count
  let mut carry = 0UL
  for i in 0..<KULISCH_LIMBS {
    let a = self.limbs[i]
    let b = other.limbs[i]
    let t = a + b
    let c1 : UInt64 = if t < a { 1UL } else { 0UL }
    let s = t + carry
    let c2 : UInt64 = if s < t { 1UL } else { 0UL }
    self.limbs[i] = s
    carry = c1 + c2
  }
}

///|
/// Return a new `Kulisch34` holding the exact sum of `self` and `other`.
pub fn Kulisch34::merge(self : Kulisch34, other : Kulisch34) -> Kulisch34 {
  let out = self.clone()
  out.add_inplace(other)
  out
}

///|
/// Round the exact accumulated fixed-point value to IEEE-754 binary64 once,
/// using strict round-to-nearest-even semantics with exact guard/round/sticky bits.
pub fn Kulisch34::finalize(self : Kulisch34) -> Double {
  if self.nan_count > 0 || (self.pos_inf_count > 0 && self.neg_inf_count > 0) {
    return 0.0 / 0.0
  }
  if self.pos_inf_count > 0 {
    return 1.0 / 0.0
  }
  if self.neg_inf_count > 0 {
    return -1.0 / 0.0
  }
  let is_neg = self.limbs[KULISCH_LIMBS - 1] >> 63 != 0UL
  let mag = FixedArray::make(KULISCH_LIMBS, 0UL)
  if is_neg {
    let mut carry = 1UL
    for i in 0..<KULISCH_LIMBS {
      let inv = self.limbs[i] ^ 0xFFFF_FFFF_FFFF_FFFFUL
      let s = inv + carry
      carry = if s < inv { 1UL } else { 0UL }
      mag[i] = s
    }
  } else {
    for i in 0..<KULISCH_LIMBS {
      mag[i] = self.limbs[i]
    }
  }
  let mut hi_limb : Int32 = -1
  for i = KULISCH_LIMBS - 1; i >= 0; i = i - 1 {
    if mag[i] != 0UL {
      hi_limb = i
      break
    }
  }
  if hi_limb < 0 {
    return 0.0
  }
  let top_bit = hi_limb * 64 + (63 - mag[hi_limb].clz())
  let sign_bit : UInt64 = if is_neg { 0x8000_0000_0000_0000UL } else { 0UL }
  if top_bit <= 52 {
    return UInt64::reinterpret_as_double(sign_bit | mag[0])
  }
  let lsb_pos = top_bit - 52
  let lsb_limb = lsb_pos >> 6
  let lsb_off = lsb_pos & 63
  let mut sig = mag[lsb_limb] >> lsb_off
  if lsb_off > 0 && lsb_limb + 1 < KULISCH_LIMBS {
    sig = sig | (mag[lsb_limb + 1] << (64 - lsb_off))
  }
  let g_pos = lsb_pos - 1
  let g_limb = g_pos >> 6
  let g_off = g_pos & 63
  let guard_bit = ((mag[g_limb] >> g_off) & 1UL) != 0UL
  let mut sticky = false
  if g_off > 0 {
    let mask = (1UL << g_off) - 1UL
    if (mag[g_limb] & mask) != 0UL {
      sticky = true
    }
  }
  if !sticky {
    for k in 0..<g_limb {
      if mag[k] != 0UL {
        sticky = true
        break
      }
    }
  }
  if guard_bit && (sticky || (sig & 1UL) != 0UL) {
    sig += 1UL
  }
  let mut biased_exp = top_bit - 51
  if sig == 0x0020_0000_0000_0000UL {
    sig = sig >> 1
    biased_exp += 1
  }
  if biased_exp >= 0x7FF {
    return UInt64::reinterpret_as_double(sign_bit | 0x7FF0_0000_0000_0000UL)
  }
  let bits = sign_bit |
    (biased_exp.to_uint64() << 52) |
    (sig & 0x000F_FFFF_FFFF_FFFFUL)
  UInt64::reinterpret_as_double(bits)
}
