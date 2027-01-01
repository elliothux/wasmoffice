///|
/// Shared `PdfObjRef`-keyed resource cache with per-page reference tracking,
/// eviction metrics, stream filter/dict helpers, and Form XObject caching.

///|
priv enum CachedPdfResource {
  CachedImage(img~ : PdfDecodedImage, byte_size~ : Int64)
  CachedForm(
    dict~ : Array[(String, @pdf_model.PdfValue)],
    content_bytes~ : Bytes,
    byte_size~ : Int64,
  )
}

///|
fn CachedPdfResource::byte_size(self : CachedPdfResource) -> Int64 {
  match self {
    CachedImage(byte_size~, ..) => byte_size
    CachedForm(byte_size~, ..) => byte_size
  }
}

///|
fn resolve_or_null(
  container : @pdf_reader.PdfContainer,
  val : @pdf_model.PdfValue,
) -> @pdf_model.PdfValue {
  container.resolve_value(val) catch {
    _ => @pdf_model.Null
  }
}

///|
/// Shared PDF resource cache tracking per-page references and residency budgets.
pub struct PdfResourceCache {
  budget : PdfPreviewBudget
  priv entries : Map[@pdf_model.PdfObjRef, CachedPdfResource]
  priv visible_pages : Map[Int32, Map[@pdf_model.PdfObjRef, Bool]]
  priv refcounts : Map[@pdf_model.PdfObjRef, Int32]
  metrics : PdfPreviewMetrics
}

///|
pub fn PdfResourceCache::new(
  budget~ : PdfPreviewBudget = PdfPreviewBudget::default(),
) -> PdfResourceCache {
  {
    budget,
    entries: Map([]),
    visible_pages: Map([]),
    refcounts: Map([]),
    metrics: PdfPreviewMetrics::new(),
  }
}

///|
pub fn PdfResourceCache::budget(self : PdfResourceCache) -> PdfPreviewBudget {
  self.budget
}

///|
pub fn PdfResourceCache::metrics(self : PdfResourceCache) -> PdfPreviewMetrics {
  self.metrics.snapshot()
}

///|
pub fn PdfResourceCache::refcount_of(
  self : PdfResourceCache,
  obj_ref : @pdf_model.PdfObjRef,
) -> Int32 {
  match self.refcounts.get(obj_ref) {
    Some(c) => c
    None => 0
  }
}

///|
fn PdfResourceCache::insert_entry(
  self : PdfResourceCache,
  obj_ref : @pdf_model.PdfObjRef,
  entry : CachedPdfResource,
) -> Unit {
  if self.entries.get(obj_ref) is Some(old) {
    self.metrics.active_resource_bytes -= old.byte_size()
  } else {
    self.metrics.active_resource_count += 1
  }
  self.entries[obj_ref] = entry
  self.metrics.active_resource_bytes += entry.byte_size()
  if self.metrics.active_resource_bytes > self.metrics.peak_resource_bytes {
    self.metrics.peak_resource_bytes = self.metrics.active_resource_bytes
  }
}

///|
fn PdfResourceCache::evict_entry(
  self : PdfResourceCache,
  obj_ref : @pdf_model.PdfObjRef,
) -> Unit {
  if self.entries.get(obj_ref) is Some(old) {
    self.entries.remove(obj_ref)
    self.metrics.active_resource_count -= 1
    self.metrics.active_resource_bytes -= old.byte_size()
    self.metrics.evicted_resource_count += 1
  }
  self.refcounts.remove(obj_ref)
}

///|
/// Retain a resource reference for `page_index` (idempotent per `(page_index, obj_ref)`).
pub fn PdfResourceCache::retain_for_page(
  self : PdfResourceCache,
  page_index : Int32,
  obj_ref : @pdf_model.PdfObjRef,
) -> Unit {
  let page_set = match self.visible_pages.get(page_index) {
    Some(s) => s
    None => {
      let s : Map[@pdf_model.PdfObjRef, Bool] = Map([])
      self.visible_pages[page_index] = s
      s
    }
  }
  if page_set.contains(obj_ref) {
    return
  }
  page_set[obj_ref] = true
  self.refcounts[obj_ref] = self.refcount_of(obj_ref) + 1
}

///|
/// Replace the retained resource set for `page_index` and evict entries hitting refcount 0.
pub fn PdfResourceCache::set_page_resources(
  self : PdfResourceCache,
  page_index : Int32,
  refs : ReadOnlyArray[@pdf_model.PdfObjRef],
) -> Unit {
  let next_set : Map[@pdf_model.PdfObjRef, Bool] = Map([])
  for r in refs {
    next_set[r] = true
  }
  if self.visible_pages.get(page_index) is Some(old_set) {
    let to_drop : Array[@pdf_model.PdfObjRef] = []
    old_set.each((r, _) => if !next_set.contains(r) { to_drop.push(r) })
    for r in to_drop {
      old_set.remove(r)
      let c = self.refcount_of(r) - 1
      if c <= 0 {
        self.evict_entry(r)
      } else {
        self.refcounts[r] = c
      }
    }
  }
  for r in refs {
    self.retain_for_page(page_index, r)
  }
  if next_set.is_empty() {
    self.visible_pages.remove(page_index)
  }
  self.evict_unreferenced()
}

///|
/// Release all resources retained by `page_index`, evicting entries whose refcount reaches 0.
pub fn PdfResourceCache::release_page(
  self : PdfResourceCache,
  page_index : Int32,
) -> Unit {
  let page_set = match self.visible_pages.get(page_index) {
    Some(s) => s
    None => return
  }
  self.visible_pages.remove(page_index)
  let refs : Array[@pdf_model.PdfObjRef] = []
  page_set.each((r, _) => refs.push(r))
  for r in refs {
    let c = self.refcount_of(r) - 1
    if c <= 0 {
      self.evict_entry(r)
    } else {
      self.refcounts[r] = c
    }
  }
}

///|
/// Evict every cached entry whose refcount is 0.
pub fn PdfResourceCache::evict_unreferenced(self : PdfResourceCache) -> Unit {
  let drop : Array[@pdf_model.PdfObjRef] = []
  self.entries.each((r, _) => if self.refcount_of(r) <= 0 { drop.push(r) })
  for r in drop {
    self.evict_entry(r)
  }
}

///|
/// Release all pages not present in `visible` and evict every unreferenced resource.
pub fn PdfResourceCache::set_visible_pages(
  self : PdfResourceCache,
  visible : ReadOnlyArray[Int32],
) -> Unit {
  let keep : Map[Int32, Bool] = Map([])
  for p in visible {
    keep[p] = true
  }
  let drop_pages : Array[Int32] = []
  self.visible_pages.each((p, _) => if !keep.contains(p) { drop_pages.push(p) })
  for p in drop_pages {
    self.release_page(p)
  }
  self.evict_unreferenced()
}

///|
/// Release all retained pages and evict all cached entries to zero residency.
pub fn PdfResourceCache::close(self : PdfResourceCache) -> Unit {
  let all_pages : Array[Int32] = []
  self.visible_pages.each((p, _) => all_pages.push(p))
  for p in all_pages {
    self.release_page(p)
  }
  let all_refs : Array[@pdf_model.PdfObjRef] = []
  self.entries.each((r, _) => all_refs.push(r))
  for r in all_refs {
    self.evict_entry(r)
  }
  self.refcounts.clear()
}

///|
fn is_supported_stream_filter(name : String) -> Bool {
  match name {
    "FlateDecode"
    | "Fl"
    | "ASCIIHexDecode"
    | "AHx"
    | "ASCII85Decode"
    | "A85"
    | "RunLengthDecode"
    | "RL" => true
    _ => false
  }
}

///|
fn first_unsupported_filter(
  container : @pdf_reader.PdfContainer,
  dict : Array[(String, @pdf_model.PdfValue)],
) -> String? {
  match @pdf_model.dict_entries_get(dict, "Filter") {
    None | Some(@pdf_model.Null) => None
    Some(raw) =>
      match resolve_or_null(container, raw) {
        @pdf_model.Name(name) =>
          if is_supported_stream_filter(name) {
            None
          } else {
            Some(name)
          }
        @pdf_model.Array(items) => {
          for item in items {
            match resolve_or_null(container, item) {
              @pdf_model.Name(name) =>
                if !is_supported_stream_filter(name) {
                  return Some(name)
                }
              _ => return Some("InvalidFilter")
            }
          }
          None
        }
        _ => Some("InvalidFilter")
      }
  }
}

///|
fn dict_positive_int(
  container : @pdf_reader.PdfContainer,
  dict : Array[(String, @pdf_model.PdfValue)],
  key : String,
) -> Int32? {
  match @pdf_model.dict_entries_get(dict, key) {
    Some(raw) =>
      match resolve_or_null(container, raw) {
        @pdf_model.Int(n) if n > 0L && n <= 2147483647L => Some(n.to_int())
        _ => None
      }
    None => None
  }
}

///|
/// Decode and cache a Form XObject content stream under `budget.max_stream_bytes`
/// and `budget.max_resource_bytes`.
pub fn PdfResourceCache::get_or_decode_form(
  self : PdfResourceCache,
  container : @pdf_reader.PdfContainer,
  obj_ref : @pdf_model.PdfObjRef,
  page_index : Int32,
  diagnostics : Array[PdfPreviewDiagnostic],
) -> (Array[(String, @pdf_model.PdfValue)], Bytes)? {
  if self.entries.get(obj_ref) is Some(CachedForm(dict~, content_bytes~, ..)) {
    self.retain_for_page(page_index, obj_ref)
    return Some((dict, content_bytes))
  }
  let stream_val = container.resolve_object(obj_ref) catch {
    err => {
      diagnostics.push(MalformedContentStream(detail=err.message()))
      return None
    }
  }
  guard stream_val is @pdf_model.Stream(dict~, ..) else {
    diagnostics.push(
      MalformedContentStream(
        detail="form XObject \{obj_ref.to_pdf_string()} is not a stream",
      ),
    )
    return None
  }
  if first_unsupported_filter(container, dict) is Some(filter) {
    diagnostics.push(UnsupportedDecoder(obj_ref~, filter~))
    return None
  }
  let avail_bytes = self.budget.max_resource_bytes -
    self.metrics.active_resource_bytes
  if avail_bytes < 0L {
    diagnostics.push(
      MalformedContentStream(
        detail="form XObject \{obj_ref.to_pdf_string()} exceeds max_resource_bytes",
      ),
    )
    return None
  }
  let form_max_bytes = avail_bytes
    .min(self.budget.max_stream_bytes.to_int64())
    .to_int()
  let content_bytes = container.decode_stream(
    stream_val,
    max_bytes=form_max_bytes,
    is_content=true,
  ) catch {
    @pdf_model.UnsupportedFilter(name~) => {
      diagnostics.push(UnsupportedDecoder(obj_ref~, filter=name))
      return None
    }
    err => {
      diagnostics.push(MalformedContentStream(detail=err.message()))
      return None
    }
  }
  self.metrics.decoded_content_streams += 1
  let size64 = content_bytes.length().to_int64()
  if self.metrics.active_resource_bytes + size64 >
    self.budget.max_resource_bytes {
    diagnostics.push(
      MalformedContentStream(
        detail="form XObject \{obj_ref.to_pdf_string()} exceeds max_resource_bytes",
      ),
    )
    return None
  }
  self.insert_entry(
    obj_ref,
    CachedForm(dict~, content_bytes~, byte_size=size64),
  )
  self.retain_for_page(page_index, obj_ref)
  Some((dict, content_bytes))
}
