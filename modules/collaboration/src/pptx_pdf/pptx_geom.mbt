///|
/// Shared P50 error type, PPTX 2x3 affine world<->local transform math,
/// resource limits, and SHA-256 asset verification registry.

///|
pub const PptxMaxGroupDepth : Int32 = 64

///|
pub const PptxMaxMovesPerBatch : Int32 = 256

///|
pub const PptxMaxAssetBytes : Int64 = 16_777_216L

///|
pub const PdfQuadRoundtripTolerancePt : Double = 0.01

///|
pub const AffineDetEpsilon : Double = 1.0e-9

///|
pub const AffineShearEpsilon : Double = 1.0e-7

///|
pub const AffineCompareEpsilon : Double = 1.0e-6

///|
#derive(Debug)
pub(all) suberror PptxPdfError {
  PptxPdfError(code~ : @protocol.CollabErrorCode, message~ : String)
}

///|
/// 2x3 affine matrix representing:
///   x' = a * x + c * y + e
///   y' = b * x + d * y + f
#derive(Eq, Debug)
pub(all) struct Affine2D {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
pub fn Affine2D::identity() -> Affine2D {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: 0.0, f: 0.0, }
}

///|
pub fn Affine2D::new(
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  e : Double,
  f : Double,
) -> Affine2D {
  { a, b, c, d, e, f, }
}

///|
pub fn Affine2D::translate(tx : Double, ty : Double) -> Affine2D {
  { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e: tx, f: ty, }
}

///|
pub fn Affine2D::scale(sx : Double, sy : Double) -> Affine2D {
  { a: sx, b: 0.0, c: 0.0, d: sy, e: 0.0, f: 0.0, }
}

///|
fn is_finite_double(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
pub fn Affine2D::is_finite(self : Affine2D) -> Bool {
  is_finite_double(self.a) &&
  is_finite_double(self.b) &&
  is_finite_double(self.c) &&
  is_finite_double(self.d) &&
  is_finite_double(self.e) &&
  is_finite_double(self.f)
}

///|
pub fn Affine2D::det(self : Affine2D) -> Double {
  self.a * self.d - self.b * self.c
}

///|
pub fn Affine2D::is_singular(self : Affine2D) -> Bool {
  !self.is_finite() || self.det().abs() <= AffineDetEpsilon
}

///|
/// Detects shear that cannot be expressed cleanly as DrawingML translate+scale+rotate(+flip).
/// Orthogonal basis columns (a, b) and (c, d) have zero dot product even under
/// non-uniform scaling and reflection.
pub fn Affine2D::has_unsupported_shear(self : Affine2D) -> Bool {
  if !self.is_finite() {
    return true
  }
  let len1 = (self.a * self.a + self.b * self.b).sqrt()
  let len2 = (self.c * self.c + self.d * self.d).sqrt()
  if len1 <= AffineDetEpsilon || len2 <= AffineDetEpsilon {
    return false
  }
  let dot = (self.a * self.c + self.b * self.d).abs()
  dot > AffineShearEpsilon * len1 * len2
}

///|
pub fn Affine2D::validate(self : Affine2D) -> Unit raise PptxPdfError {
  guard self.is_finite() else {
    raise PptxPdfError(
      code=Unsupported,
      message="Affine transform contains non-finite component",
    )
  }
  guard !self.is_singular() else {
    raise PptxPdfError(
      code=Unsupported,
      message="Affine transform is singular (determinant near zero)",
    )
  }
  guard !self.has_unsupported_shear() else {
    raise PptxPdfError(
      code=Unsupported,
      message="Affine transform contains unsupported shear",
    )
  }
}

///|
/// Matrix product `self * other` (applies `other` first, then `self`).
pub fn Affine2D::mul(self : Affine2D, other : Affine2D) -> Affine2D {
  {
    a: self.a * other.a + self.c * other.b,
    b: self.b * other.a + self.d * other.b,
    c: self.a * other.c + self.c * other.d,
    d: self.b * other.c + self.d * other.d,
    e: self.a * other.e + self.c * other.f + self.e,
    f: self.b * other.e + self.d * other.f + self.f,
  }
}

///|
pub fn Affine2D::inverse(self : Affine2D) -> Affine2D raise PptxPdfError {
  self.validate()
  let d = self.det()
  let inv_d = 1.0 / d
  let ia = self.d * inv_d
  let ib = -self.b * inv_d
  let ic = -self.c * inv_d
  let id = self.a * inv_d
  let ie = -(ia * self.e + ic * self.f)
  let if_ = -(ib * self.e + id * self.f)
  let res : Affine2D = { a: ia, b: ib, c: ic, d: id, e: ie, f: if_, }
  res.validate()
  res
}

///|
pub fn Affine2D::apply_point(
  self : Affine2D,
  x : Double,
  y : Double,
) -> (Double, Double) {
  (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
}

///|
/// Deterministic rounding to fixed decimal precision to keep EMU/pt projections stable.
pub fn round_fixed(v : Double, scale : Double) -> Double {
  let scaled = v * scale
  let rounded = if scaled >= 0.0 {
    (scaled + 0.5).floor()
  } else {
    (scaled - 0.5).ceil()
  }
  let out = rounded / scale
  if out == 0.0 {
    0.0
  } else {
    out
  }
}

///|
pub fn Affine2D::quantize(self : Affine2D, scale~ : Double = 1.0e6) -> Affine2D {
  {
    a: round_fixed(self.a, scale),
    b: round_fixed(self.b, scale),
    c: round_fixed(self.c, scale),
    d: round_fixed(self.d, scale),
    e: round_fixed(self.e, scale),
    f: round_fixed(self.f, scale),
  }
}

///|
pub fn Affine2D::approx_eq(
  self : Affine2D,
  other : Affine2D,
  tol~ : Double = AffineCompareEpsilon,
) -> Bool {
  (self.a - other.a).abs() <= tol &&
  (self.b - other.b).abs() <= tol &&
  (self.c - other.c).abs() <= tol &&
  (self.d - other.d).abs() <= tol &&
  (self.e - other.e).abs() <= tol &&
  (self.f - other.f).abs() <= tol
}

///|
/// Converts a child world transform into the parent group's local coordinate space.
/// Rejects singular, non-finite, or unshearable parent/child/result transforms.
pub fn world_to_local(
  parent_world : Affine2D,
  child_world : Affine2D,
) -> Affine2D raise PptxPdfError {
  child_world.validate()
  let inv_parent = parent_world.inverse()
  let local_xf = inv_parent.mul(child_world).quantize()
  local_xf.validate()
  local_xf
}

///|
/// Converts a local transform inside a parent group into world coordinates.
pub fn local_to_world(
  parent_world : Affine2D,
  child_local : Affine2D,
) -> Affine2D raise PptxPdfError {
  parent_world.validate()
  child_local.validate()
  let world = parent_world.mul(child_local).quantize()
  world.validate()
  world
}

///|
/// Validates that the caller observed the parent's current transform revision.
pub fn validate_parent_transform_revision(
  expected_rev : String,
  actual_rev : String,
  expected_world : Affine2D?,
  actual_world : Affine2D,
) -> Unit raise PptxPdfError {
  if !expected_rev.is_empty() && expected_rev != actual_rev {
    raise PptxPdfError(
      code=Conflict,
      message="Stale parent revision '\{expected_rev}'; current is '\{actual_rev}'",
    )
  }
  match expected_world {
    Some(ew) => {
      ew.validate()
      if !ew.approx_eq(actual_world) {
        raise PptxPdfError(
          code=Conflict,
          message="Stale parent world transform does not match current parent transform",
        )
      }
    }
    None => ()
  }
}

///|
fn format_affine_digest(m : Affine2D) -> String {
  let q = m.quantize(scale=1.0e4)
  "(\{q.a},\{q.b},\{q.c},\{q.d},\{q.e},\{q.f})"
}

///|
/// Checks whether `s` is a valid lowercase or uppercase 64-hex-digit SHA-256 string.
pub fn is_valid_sha256_hex(s : String) -> Bool {
  if s.length() != 64 {
    return false
  }
  for i in 0..<64 {
    let ch = s[i].to_int()
    let ok = (ch >= 48 && ch <= 57) ||
      (ch >= 65 && ch <= 70) ||
      (ch >= 97 && ch <= 102)
    if !ok {
      return false
    }
  }
  true
}

///|
fn rotr32(x : UInt32, n : Int32) -> UInt32 {
  (x >> n) | (x << (32 - n))
}

///|
let sha256_k : FixedArray[UInt32] = [
  0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U,
  0xab1c5ed5U, 0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU,
  0x9bdc06a7U, 0xc19bf174U, 0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU,
  0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU, 0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U,
  0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U, 0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU,
  0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U, 0xa2bfe8a1U, 0xa81a664bU,
  0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U, 0x19a4c116U,
  0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
  0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U,
  0xc67178f2U,
]

///|
fn u32_to_hex_into(buf : StringBuilder, v : UInt32) -> Unit {
  let digits = "0123456789abcdef"
  for shift = 28; shift >= 0; shift = shift - 4 {
    let nibble = ((v >> shift) & 0x0fU).reinterpret_as_int()
    buf.write_char(digits[nibble].to_int().unsafe_to_char())
  }
}

///|
/// Computes a lowercase SHA-256 hex digest over arbitrary bytes.
pub fn sha256_hex(data : Bytes) -> String {
  let mut h0 : UInt32 = 0x6a09e667U
  let mut h1 : UInt32 = 0xbb67ae85U
  let mut h2 : UInt32 = 0x3c6ef372U
  let mut h3 : UInt32 = 0xa54ff53aU
  let mut h4 : UInt32 = 0x510e527fU
  let mut h5 : UInt32 = 0x9b05688cU
  let mut h6 : UInt32 = 0x1f83d9abU
  let mut h7 : UInt32 = 0x5be0cd19U

  let len = data.length()
  let bit_len = len.to_uint64() * 8UL
  let rem = (len + 9) % 64
  let pad_len = if rem == 0 { 0 } else { 64 - rem }
  let total_len = len + 9 + pad_len
  let padded = FixedArray::make(total_len, b'\x00')
  for i in 0..<len {
    padded[i] = data[i]
  }
  padded[len] = b'\x80'
  for i in 0..<8 {
    let shift = (7 - i) * 8
    padded[total_len - 8 + i] = ((bit_len >> shift) & 0xffUL).to_byte()
  }

  let w = FixedArray::make(64, 0U)
  let mut offset = 0
  while offset < total_len {
    for i in 0..<16 {
      let j = offset + i * 4
      w[i] = (padded[j].to_uint() << 24) |
        (padded[j + 1].to_uint() << 16) |
        (padded[j + 2].to_uint() << 8) |
        padded[j + 3].to_uint()
    }
    for i in 16..<64 {
      let s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3)
      let s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10)
      w[i] = w[i - 16] + s0 + w[i - 7] + s1
    }
    let mut a = h0
    let mut b = h1
    let mut c = h2
    let mut d = h3
    let mut e = h4
    let mut f = h5
    let mut g = h6
    let mut h = h7
    for i in 0..<64 {
      let s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
      let ch = (e & f) ^ (e.lnot() & g)
      let temp1 = h + s1 + ch + sha256_k[i] + w[i]
      let s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
      let maj = (a & b) ^ (a & c) ^ (b & c)
      let temp2 = s0 + maj
      h = g
      g = f
      f = e
      e = d + temp1
      d = c
      c = b
      b = a
      a = temp1 + temp2
    }
    h0 = h0 + a
    h1 = h1 + b
    h2 = h2 + c
    h3 = h3 + d
    h4 = h4 + e
    h5 = h5 + f
    h6 = h6 + g
    h7 = h7 + h
    offset = offset + 64
  }
  let out = StringBuilder()
  u32_to_hex_into(out, h0)
  u32_to_hex_into(out, h1)
  u32_to_hex_into(out, h2)
  u32_to_hex_into(out, h3)
  u32_to_hex_into(out, h4)
  u32_to_hex_into(out, h5)
  u32_to_hex_into(out, h6)
  u32_to_hex_into(out, h7)
  out.to_string()
}

///|
/// Registered media asset metadata verified by SHA-256 digest and byte limit.
#derive(Eq, Debug)
pub(all) struct AssetEntry {
  sha256 : String
  byte_len : Int64
  content_type : String
}

///|
/// Tracks available attachments referenced by PPTX image nodes.
pub struct AssetRegistry {
  entries : Map[String, AssetEntry]
  max_asset_bytes : Int64
}

///|
pub fn AssetRegistry::new(
  max_asset_bytes~ : Int64 = PptxMaxAssetBytes,
) -> AssetRegistry {
  { entries: Map([]), max_asset_bytes, }
}

///|
pub fn AssetRegistry::register_digest(
  self : AssetRegistry,
  sha256 : String,
  byte_len : Int64,
  content_type : String,
) -> AssetEntry raise PptxPdfError {
  let normalized = sha256.to_lower()
  guard is_valid_sha256_hex(normalized) else {
    raise PptxPdfError(
      code=Unsupported,
      message="Invalid SHA-256 asset digest '\{sha256}'",
    )
  }
  guard byte_len >= 0L else {
    raise PptxPdfError(
      code=Unsupported,
      message="Asset byte length must be non-negative",
    )
  }
  guard byte_len <= self.max_asset_bytes else {
    raise PptxPdfError(
      code=LimitExceeded,
      message="Asset size \{byte_len} exceeds max_asset_bytes \{self.max_asset_bytes}",
    )
  }
  let entry : AssetEntry = { sha256: normalized, byte_len, content_type, }
  self.entries[normalized] = entry
  entry
}

///|
pub fn AssetRegistry::register_bytes(
  self : AssetRegistry,
  data : Bytes,
  content_type : String,
  expected_sha256? : String,
) -> AssetEntry raise PptxPdfError {
  let byte_len = data.length().to_int64()
  guard byte_len <= self.max_asset_bytes else {
    raise PptxPdfError(
      code=LimitExceeded,
      message="Asset size \{byte_len} exceeds max_asset_bytes \{self.max_asset_bytes}",
    )
  }
  let digest = sha256_hex(data)
  match expected_sha256 {
    Some(exp) => {
      let norm = exp.to_lower()
      guard is_valid_sha256_hex(norm) else {
        raise PptxPdfError(
          code=Unsupported,
          message="Invalid expected SHA-256 digest '\{exp}'",
        )
      }
      guard digest == norm else {
        raise PptxPdfError(
          code=Conflict,
          message="Asset SHA-256 mismatch: expected \{norm}, got \{digest}",
        )
      }
    }
    None => ()
  }
  self.register_digest(digest, byte_len, content_type)
}

///|
pub fn AssetRegistry::has_digest(self : AssetRegistry, sha256 : String) -> Bool {
  self.entries.contains(sha256.to_lower())
}

///|
pub fn AssetRegistry::verify_digest(
  self : AssetRegistry,
  sha256 : String,
) -> Unit raise PptxPdfError {
  let norm = sha256.to_lower()
  guard is_valid_sha256_hex(norm) else {
    raise PptxPdfError(
      code=Unsupported,
      message="Invalid SHA-256 asset digest '\{sha256}'",
    )
  }
  guard self.entries.contains(norm) else {
    raise PptxPdfError(
      code=MissingDependency,
      message="Missing asset with SHA-256 digest \{norm}",
    )
  }
}

///|
pub fn AssetRegistry::verify_all(
  self : AssetRegistry,
  digests : Array[String],
) -> Unit raise PptxPdfError {
  for d in digests {
    self.verify_digest(d)
  }
}
