///|
/// In-memory input/output slot stores shared across WasmGC and native FFI boundaries.
/// Clears backing slot array immediately when live count drops to zero so long-lived
/// sessions never accumulate empty slots.

///|
pub struct InputList {
  items : Array[Bytes]
}

///|
pub fn InputList::new() -> InputList {
  { items: [], }
}

///|
pub fn InputList::push(self : InputList, bytes : Bytes) -> Unit {
  self.items.push(bytes)
}

///|
pub fn InputList::get(self : InputList, index : Int32) -> Bytes? {
  self.items.get(index)
}

///|
pub fn InputList::length(self : InputList) -> Int32 {
  self.items.length()
}

///|
pub struct OutputStore {
  slots : Array[Bytes?]
  mut live_count : Int32
}

///|
pub fn OutputStore::new() -> OutputStore {
  { slots: [], live_count: 0, }
}

///|
pub fn OutputStore::push(self : OutputStore, bytes : Bytes) -> Int32 {
  let slot = self.slots.length()
  self.slots.push(Some(bytes))
  self.live_count += 1
  slot
}

///|
pub fn OutputStore::take_opt(self : OutputStore, slot : Int32) -> Bytes? {
  if slot < 0 || slot >= self.slots.length() {
    return None
  }
  let out = self.slots[slot]
  if out is Some(_) {
    self.slots[slot] = None
    self.live_count -= 1
    if self.live_count <= 0 {
      self.live_count = 0
      self.slots.clear()
    }
  }
  out
}

///|
pub fn OutputStore::take(self : OutputStore, slot : Int32) -> Bytes {
  match self.take_opt(slot) {
    Some(bytes) => bytes
    None => Bytes::make(0, b'\x00')
  }
}

///|
pub fn OutputStore::take_latest(self : OutputStore) -> Bytes? {
  let mut idx = self.slots.length() - 1
  let mut found : Bytes? = None
  while idx >= 0 {
    if self.slots[idx] is Some(bytes) {
      found = Some(bytes)
      break
    }
    idx -= 1
  }
  self.slots.clear()
  self.live_count = 0
  found
}

///|
pub fn OutputStore::clear(self : OutputStore) -> Unit {
  self.slots.clear()
  self.live_count = 0
}

///|
pub fn OutputStore::slot_count(self : OutputStore) -> Int32 {
  self.slots.length()
}

///|
pub fn OutputStore::live_len(self : OutputStore) -> Int32 {
  self.live_count
}
