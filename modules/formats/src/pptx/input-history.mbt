///|
const HistoryEntryLimit : Int32 = 100

///|
const HistoryByteLimit : Int32 = 4194304

///|
const HistoryMediaByteLimit : Int32 = 67108864

///|
fn Session::record_history(
  self : Session,
  entry : History,
  input_group : Int32?,
) -> Unit {
  let input_group = if entry.created.is_empty() &&
    entry.created_parts.is_empty() &&
    entry.created_media.is_empty() &&
    entry.changed_workbooks.is_empty() &&
    entry.deleted.is_empty() &&
    entry.removed.is_empty() &&
    entry.removed_media.is_empty() &&
    entry.before_removed == entry.after_removed {
    input_group
  } else {
    None
  }
  if input_group is Some(_) &&
    self.input_group == input_group &&
    self.redo.is_empty() &&
    entry.before.anchor == entry.before.focus &&
    self.history.last() is Some(old) &&
    old.after == entry.before &&
    old.after_content_revision == entry.before_content_revision &&
    old.bytes <= HistoryByteLimit - entry.bytes {
    while entry.bytes > HistoryByteLimit - self.history_bytes {
      self.history_bytes -= self.history.remove(0).bytes
    }
    if entry.edits is [(part, next)] &&
      old.edits.last() is Some((previous_part, previous)) &&
      part == previous_part &&
      previous.join_insert(next) is Some(joined) {
      old.edits[old.edits.length() - 1] = (part, joined)
    } else {
      old.edits.append(entry.edits)
    }
    old.after = entry.after
    old.after_content_revision = entry.after_content_revision
    old.bytes += entry.bytes
    self.history_bytes += entry.bytes
    return
  }
  for old in self.redo {
    self.history_bytes -= old.bytes
  }
  self.redo.clear()
  if self.capture_batch_history {
    self.history.push(entry)
    let next_bytes = self.history_bytes.to_int64() + entry.bytes.to_int64()
    self.history_bytes = next_bytes.min(2147483647L).to_int()
    self.input_group = None
    return
  }
  let mut retained_media = if entry.media_bytes == 0 {
    0
  } else {
    self.history.fold(init=0, (sum, old) => sum + old.media_bytes)
  }
  let media_limit = HistoryMediaByteLimit.max(entry.media_bytes)
  while self.history.length() >= HistoryEntryLimit ||
        entry.bytes > HistoryByteLimit - self.history_bytes ||
        (
          entry.media_bytes > 0 &&
          entry.media_bytes > media_limit - retained_media
        ) {
    let removed = self.history.remove(0)
    self.history_bytes -= removed.bytes
    if entry.media_bytes > 0 {
      retained_media -= removed.media_bytes
    }
  }
  self.history.push(entry)
  self.history_bytes += entry.bytes
  self.input_group = input_group
}
