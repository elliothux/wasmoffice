///|
#derive(Eq, Hash, Debug)
pub(all) enum SourceKind {
  Embedded
  System
  OfficialPack
  HttpPack
  LocalPack
  DshHost
  BrowserLocal
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum TrustLevel {
  Verified
  LocalTrusted
  Unverified
}

///|
#derive(Eq, Hash, Debug)
pub(all) struct SourceFace {
  source_key : String
  face_id : String
}

///|
#derive(Eq, Hash, Debug)
pub(all) struct ContentFace {
  sfnt_key : String
  face_index : Int32
}

///|
#derive(Eq, Hash, Debug)
pub(all) struct FaceHandle(Int32)

///|
pub fn FaceHandle::id(self : FaceHandle) -> Int32 {
  let FaceHandle(id) = self
  id
}

///|
#derive(Eq, Hash, Debug)
pub(all) struct InstanceHandle(Int32)

///|
pub fn InstanceHandle::id(self : InstanceHandle) -> Int32 {
  let InstanceHandle(id) = self
  id
}

///|
#derive(Eq, Debug)
pub(all) struct AxisCoord {
  tag : String
  value : Double
}

///|
#derive(Eq, Debug)
pub(all) struct FontInstance {
  content_face : ContentFace
  design_coords : Array[AxisCoord]
  normalized_coords : Array[Int32]
}

///|
#derive(Eq, Debug)
pub(all) struct FontBudget {
  max_active_faces_per_doc : Int32
  max_resident_bytes : Int32
  max_single_file_bytes : Int32
  max_decompressed_woff2_bytes : Int32
  max_in_flight_decode_bytes : Int32
  max_catalog_faces : Int32
  max_bitmap_pixels : Int32
  max_bitmap_batch_bytes : Int32
  max_concurrent_fetches : Int32
  max_fetch_rounds_per_stage : Int32
}

///|
pub fn FontBudget::browser_default() -> FontBudget {
  let mib = 1024 * 1024
  {
    max_active_faces_per_doc: 48,
    max_resident_bytes: 96 * mib,
    max_single_file_bytes: 48 * mib,
    max_decompressed_woff2_bytes: 48 * mib,
    max_in_flight_decode_bytes: 64 * mib,
    max_catalog_faces: 4096,
    max_bitmap_pixels: 512 * 512,
    max_bitmap_batch_bytes: 8 * mib,
    max_concurrent_fetches: 4,
    max_fetch_rounds_per_stage: 4,
  }
}

///|
pub fn FontBudget::node_default() -> FontBudget {
  let mib = 1024 * 1024
  {
    max_active_faces_per_doc: 96,
    max_resident_bytes: 256 * mib,
    max_single_file_bytes: 64 * mib,
    max_decompressed_woff2_bytes: 64 * mib,
    max_in_flight_decode_bytes: 192 * mib,
    max_catalog_faces: 8192,
    max_bitmap_pixels: 1024 * 1024,
    max_bitmap_batch_bytes: 16 * mib,
    max_concurrent_fetches: 8,
    max_fetch_rounds_per_stage: 4,
  }
}

///|
#derive(Eq, Debug)
pub(all) enum FontMode {
  Interactive
  Strict
}

///|
#derive(Eq, Debug)
pub(all) struct FontPolicy {
  mode : FontMode
  allow_synthetic_bold : Bool
  allow_metric_equivalents : Bool
  aliases : Map[String, Array[String]]
  default_sans : Array[String]
  default_serif : Array[String]
  default_mono : Array[String]
  default_cjk : Array[String]
  default_math : Array[String]
  default_emoji : Array[String]
  strict_allowed_aliases : Array[String]
  strict_allowed_metric_equivalents : Array[String]
  strict_allowed_synthetic_bold : Array[String]
}

///|
pub fn FontPolicy::default() -> FontPolicy {
  {
    mode: Interactive,
    allow_synthetic_bold: true,
    allow_metric_equivalents: true,
    aliases: {
      "Cambria Math": [
        "DejaVu Math TeX Gyre", "STIX Two Math", "Latin Modern Math",
      ],
      "Arial": ["Liberation Sans", "Arimo"],
      "Times New Roman": ["Liberation Serif", "Tinos"],
      "Courier New": ["Liberation Mono", "Cousine"],
      "Calibri": ["Carlito", "Liberation Sans"],
      "Cambria": ["Caladea", "Liberation Serif"],
    },
    default_sans: [],
    default_serif: [],
    default_mono: [],
    default_cjk: [],
    default_math: [
      "Cambria Math", "DejaVu Math TeX Gyre", "Latin Modern Math", "STIX Two Math",
      "Libertinus Math",
    ],
    default_emoji: [],
    strict_allowed_aliases: [],
    strict_allowed_metric_equivalents: [],
    strict_allowed_synthetic_bold: [],
  }
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum PinScope {
  Layout
  Draw
  Export
  Pending
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum ColorKind {
  None
  ColrV0
  ColrV1
  Sbix
  Cbdt
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum GenericFamily {
  SansSerif
  Serif
  Monospace
  Cjk
  Math
  Emoji
  Symbol
  Unknown
}

///|
pub fn sha256_hex(bytes : BytesView) -> String {
  let sb = StringBuilder(capacity=64)
  for byte in @crypto.sha256(bytes) {
    sb.write_string(byte.to_int().to_string(radix=16).pad_start(2, '0'))
  }
  sb.to_string()
}
