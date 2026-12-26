///|
#derive(Eq, ToJson, @json.FromJson)
pub(all) struct ProviderCitationInput {
  sourceId : String
  tag : String?
  kind : String?
  author : String
  title : String
  year : String
  publisher : String
  url : String
  displayText : String
  allowStaticFallback : Bool
}

///|
pub extend ProviderCitationInput with Eq::{equal, not_equal}

///|
pub extend ProviderCitationInput with ToJson::{to_json}

///|
pub extend ProviderCitationInput with @json.FromJson::{from_json}

///|
fn derive_provider_source_tag(
  source_id : String,
  existing : Set[String],
) -> String raise @failure.Failure {
  let digest = @crypto.sha256(@utf8.encode(source_id))
  let hash_hex = StringBuilder()
  for i in 0..<4 {
    hash_hex.write_string(
      digest[i].to_int().to_string(radix=16).pad_start(2, '0'),
    )
  }
  let prefix = StringBuilder()
  let mut prefix_len = 0
  for ch in source_id {
    if prefix_len >= 48 {
      break
    }
    if (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '_' ||
      ch == '-' {
      prefix.write_char(ch)
      prefix_len += 1
    }
  }
  let head = if prefix_len == 0 { "src" } else { prefix.to_string() }
  let base = head + "-" + hash_hex.to_string()
  if !existing.contains(base) {
    return base
  }
  for i in 2..<=513 {
    let candidate = base + "-" + i.to_string()
    if candidate.length() <= SourceTagUnits && !existing.contains(candidate) {
      return candidate
    }
  }
  @failure.reject("limit-exceeded", "Unable to allocate unique citation tag")
}

///|
fn validate_provider_citation_input(
  entry : ProviderCitationInput,
) -> String raise @failure.Failure {
  check_source_id(entry.sourceId)
  let kind = match entry.kind {
    Some(value) if !value.is_empty() => value
    _ => "Misc"
  }
  guard ["Book", "JournalArticle", "InternetSite", "Report", "Misc"].contains(
    kind,
  ) else {
    @failure.reject("invalid-operation", "Unsupported bibliography source kind")
  }
  if entry.tag is Some(tag) && !tag.is_empty() {
    check_source_tag(tag)
  }
  guard source_text(entry.title, SourceTitleUnits) &&
    source_text(entry.author, SourceAuthorUnits) &&
    source_text(entry.year, SourceYearUnits) &&
    source_text(entry.publisher, SourcePublisherUnits) &&
    source_text(entry.url, SourceUrlUnits) else {
    @failure.reject("invalid-operation", "Invalid bibliography source fields")
  }
  guard entry.displayText.length() <= SourceDisplayTextUnits &&
    valid_inline_input(entry.displayText) &&
    !entry.displayText.contains("\n") &&
    !entry.displayText.contains("\u2028") &&
    !has_region_break(entry.displayText) &&
    !entry.displayText.contains("\ufffc") else {
    @failure.reject("invalid-operation", "Invalid citation displayText")
  }
  kind
}

///|
fn provider_fallback_text(entry : ProviderCitationInput) -> String {
  if !entry.displayText.trim().is_empty() {
    return entry.displayText
  }
  let lead = if !entry.author.trim().is_empty() {
    entry.author
  } else if !entry.title.trim().is_empty() {
    entry.title
  } else {
    entry.sourceId
  }
  "(" +
  lead +
  (if entry.year.trim().is_empty() { "" } else { ", " + entry.year }) +
  ")"
}

///|
/// Inserts a restricted bibliographic citation from a host provider as a native updatable
/// Word CITATION field + source entry in one atomic undoable edit, deduplicating by sourceId.
/// Falls back to static text only when `allowStaticFallback` is true.
pub fn Session::insert_provider_citation(
  self : Session,
  revision : Int32,
  entry : ProviderCitationInput,
  probe~ : @layout.TextProbe,
  profile~ : Map[String, String],
  images~ : @layout.Images,
) -> Json raise @failure.Failure {
  self.check_revision(revision)
  self.check_document_protection()
  let kind = validate_provider_citation_input(entry)
  guard self.selection is Some(selection) else {
    @failure.reject("invalid-position", "Select a document position first")
  }
  self.check_position(selection.anchor)
  self.check_position(selection.focus)
  let mut deduplicated = false
  let mut effective_tag = ""
  let mut warning = ""
  let mut existing_part : (String, @xml.Document)? = None
  let mut existing_records : Array[SourceRecord] = []
  let mut can_try_field = true
  try {
    let part = self.bibliography_part()
    existing_part = part
    if part is Some((_, doc)) {
      existing_records = read_bibliography_sources(WordTree::new(doc))
    }
  } catch {
    @failure.Failure(code="protected-content", message~, ..) => {
      can_try_field = false
      warning = "Static text only: " + message
    }
    @failure.Failure(..) as err => raise err
  }
  if can_try_field {
    let existing_tags : Set[String] = Set([])
    let mut matched : SourceRecord? = None
    for record in existing_records {
      existing_tags.insert(record.value.tag)
      if record.source_id == entry.sourceId {
        matched = Some(record)
      }
    }
    if matched is None {
      for record in existing_records {
        if record.source_id.is_empty() && record.value.tag == entry.sourceId {
          matched = Some(record)
          break
        }
      }
    }
    if matched is Some(record) {
      deduplicated = true
      effective_tag = record.value.tag
      let val = record.value
      if !record.reason.is_empty() || !record.author_reason.is_empty() {
        can_try_field = false
        warning = "Static text only: existing bibliography source has unsupported metadata"
      } else if val.author.is_empty() && val.title.is_empty() {
        can_try_field = false
        warning = "Static text only: existing bibliography source lacks author and title"
      }
    } else {
      effective_tag = match entry.tag {
        Some(tag) if !tag.is_empty() => {
          guard !existing_tags.contains(tag) else {
            @failure.reject(
              "invalid-operation", "Citation tag is already bound to a different sourceId",
            )
          }
          tag
        }
        _ => derive_provider_source_tag(entry.sourceId, existing_tags)
      }
      if existing_records.length() >= 512 {
        @failure.reject(
          "limit-exceeded", "Bibliography source limit (512) reached",
        )
      }
      if entry.title.trim().is_empty() {
        can_try_field = false
        warning = "Static text only: citation source lacks a title required for an updatable Word bibliography entry"
      }
    }
  }
  if can_try_field && self.tracking_context is Some(_) {
    can_try_field = false
    warning = "Static text only: updatable citation fields require revision recording to be off"
  }
  if can_try_field {
    let doc_tree = WordTree::new(self.document())
    if doc_tree.selected_control_range(selection) is Some(_) {
      can_try_field = false
      warning = "Static text only: content controls cannot host an updatable CITATION field"
    }
  }
  if can_try_field {
    let parts = self.parts.copy()
    let part_edits : Map[String, Array[@xml.Edit]] = Map([])
    let created : Map[String, @xml.Document] = Map([])
    if !deduplicated {
      let source_value : BibliographySource = {
        tag: effective_tag,
        kind,
        author: entry.author,
        title: entry.title,
        year: entry.year,
        publisher: entry.publisher,
        url: entry.url,
      }
      check_bibliography_source(source_value)
      let (part_name, original_part) = existing_part.unwrap_or_else(() => {
        self.create_source_part(parts, part_edits, created)
      })
      let part_tree = WordTree::new(original_part)
      let (candidate_part, step) = append_part_xml(
        original_part,
        source_markup(
          part_tree.nodes[part_tree.order[0]].uri,
          source_value,
          source_id=entry.sourceId,
        ),
      )
      ignore(read_bibliography_sources(WordTree::new(candidate_part)))
      parts[part_name] = candidate_part
      if created.contains(part_name) {
        created[part_name] = candidate_part
      } else {
        part_edits.get_or_init(part_name, () => []).push(step)
      }
    }
    let prepared = Some(
      self.prepare_body_page_field(
        "CITATION:" + effective_tag,
        probe~,
        profile~,
        images~,
        parts~,
        part_edits~,
        created~,
      ),
    ) catch {
      @failure.Failure(
        code="protected-content"
        | "unsupported-layout",
        message~,
        ..
      ) => {
        warning = "Static text only: " + message
        None
      }
      @failure.Failure(..) as err => raise err
    }
    if prepared is Some((edit, candidate)) {
      let working = { ..self, parts, }
      let inserted_text = working.citation_text(effective_tag)
      self.commit_edit(edit, candidate, parts~)
      return {
        "inserted": Json(true),
        "updatable": Json(true),
        "deduplicated": Json(deduplicated),
        "sourceId": Json(entry.sourceId),
        "tag": Json(effective_tag),
        "insertedText": Json(inserted_text),
        "warning": Json(""),
        "state": self.edit_result(edit.paragraphs),
      }
    }
  }
  if !entry.allowStaticFallback {
    return {
      "inserted": Json(false),
      "updatable": Json(false),
      "deduplicated": Json(deduplicated),
      "sourceId": Json(entry.sourceId),
      "tag": Json(effective_tag),
      "insertedText": Json(""),
      "warning": Json(warning),
      "state": self.edit_state(),
    }
  }
  let fallback = provider_fallback_text(entry)
  let prepared = self.prepare_range(selection, fallback)
  match prepared {
    Some(edit) => {
      if edit.edit.bytes == 0 {
        return {
          "inserted": Json(false),
          "updatable": Json(false),
          "deduplicated": Json(deduplicated),
          "sourceId": Json(entry.sourceId),
          "tag": Json(effective_tag),
          "insertedText": Json(""),
          "warning": Json(warning),
          "state": self.edit_state(),
        }
      }
      self.commit_edit(edit.edit, edit.document, tracking_edit=true)
      {
        "inserted": Json(true),
        "updatable": Json(false),
        "deduplicated": Json(deduplicated),
        "sourceId": Json(entry.sourceId),
        "tag": Json(effective_tag),
        "insertedText": Json(fallback),
        "warning": Json(warning),
        "state": self.edit_result(edit.edit.paragraphs),
      }
    }
    None =>
      {
        "inserted": Json(false),
        "updatable": Json(false),
        "deduplicated": Json(deduplicated),
        "sourceId": Json(entry.sourceId),
        "tag": Json(effective_tag),
        "insertedText": Json(""),
        "warning": Json(warning),
        "state": self.edit_state(),
      }
  }
}
