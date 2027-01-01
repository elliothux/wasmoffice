///|
/// Monotonic read-epoch tracking (never rolled back by `CalcWorkbook::restore`)
/// and 64-row stripe bucket indexing for same-sheet dynamic-array spill regions.

///|
const SPILL_ROW_BUCKET_HEIGHT : Int32 = 64

///|
const SPILL_TALL_BUCKET_THRESHOLD : Int32 = 16

///|
/// Return the monotonic read epoch incremented on every workbook mutation
/// (including `restore()`). Unlike `calc_revision()`, this counter never rolls back.
pub fn CalcWorkbook::read_epoch(self : CalcWorkbook) -> UInt64 {
  self.read_epoch_val
}

///|
fn CalcWorkbook::bump_read_epoch(self : CalcWorkbook) -> Unit {
  self.read_epoch_val += 1UL
}

///|
fn spill_row_bucket(row : Int32) -> Int32 {
  if row <= 0 {
    0
  } else {
    row / SPILL_ROW_BUCKET_HEIGHT
  }
}

///|
fn spill_region_bucket_span(reg : SpillRegion) -> (Int32, Int32) {
  let b1 = spill_row_bucket(reg.anchor.row)
  let r2 = if reg.rows > 0 {
    reg.anchor.row + reg.rows - 1
  } else {
    reg.anchor.row
  }
  let b2 = spill_row_bucket(r2)
  (b1, b2)
}

///|
fn is_tall_spill_span(b1 : Int32, b2 : Int32) -> Bool {
  b2 - b1 + 1 > SPILL_TALL_BUCKET_THRESHOLD
}

///|
fn clone_spill_row_buckets(
  src : Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]],
) -> Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]] {
  let out : Map[Int32, Map[Int32, Map[CellKey, SpillRegion]]] = Map([])
  src.each((sid, buckets) => {
    let copy_buckets : Map[Int32, Map[CellKey, SpillRegion]] = Map([])
    buckets.each((b, regs) => {
      let copy_regs : Map[CellKey, SpillRegion] = Map([])
      regs.each((k, v) => copy_regs[k] = v)
      copy_buckets[b] = copy_regs
    })
    out[sid] = copy_buckets
  })
  out
}

///|
fn CalcWorkbook::index_spill_region(
  self : CalcWorkbook,
  anchor : CellKey,
  reg : SpillRegion,
) -> Unit {
  let (b1, b2) = spill_region_bucket_span(reg)
  if is_tall_spill_span(b1, b2) {
    let tall = match self.spill_tall_by_sheet.get(anchor.sheet_id) {
      Some(m) => m
      None => {
        let created : Map[CellKey, SpillRegion] = Map([])
        self.spill_tall_by_sheet[anchor.sheet_id] = created
        created
      }
    }
    tall[anchor] = reg
    return
  }
  let sheet_buckets = match self.spill_row_buckets.get(anchor.sheet_id) {
    Some(m) => m
    None => {
      let created : Map[Int32, Map[CellKey, SpillRegion]] = Map([])
      self.spill_row_buckets[anchor.sheet_id] = created
      created
    }
  }
  for b in b1..<=b2 {
    let bucket = match sheet_buckets.get(b) {
      Some(m) => m
      None => {
        let created : Map[CellKey, SpillRegion] = Map([])
        sheet_buckets[b] = created
        created
      }
    }
    bucket[anchor] = reg
  }
}

///|
fn CalcWorkbook::unindex_spill_region(
  self : CalcWorkbook,
  anchor : CellKey,
  reg : SpillRegion,
) -> Unit {
  let (b1, b2) = spill_region_bucket_span(reg)
  if is_tall_spill_span(b1, b2) {
    match self.spill_tall_by_sheet.get(anchor.sheet_id) {
      Some(tall) => {
        tall.remove(anchor)
        if tall.is_empty() {
          self.spill_tall_by_sheet.remove(anchor.sheet_id)
        }
      }
      None => ()
    }
    return
  }
  match self.spill_row_buckets.get(anchor.sheet_id) {
    None => ()
    Some(sheet_buckets) => {
      for b in b1..<=b2 {
        match sheet_buckets.get(b) {
          Some(bucket) => {
            bucket.remove(anchor)
            if bucket.is_empty() {
              sheet_buckets.remove(b)
            }
          }
          None => ()
        }
      }
      if sheet_buckets.is_empty() {
        self.spill_row_buckets.remove(anchor.sheet_id)
      }
    }
  }
}
