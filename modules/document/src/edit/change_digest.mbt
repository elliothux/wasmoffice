///|
/// Deterministic change-op digesting and paragraph-touch classification for
/// `DocumentSession` candidate rebase and tamper-evident transaction logs.

///|
fn hash_opt_i32(h : DigestHasher, v : Int32?) -> Unit {
  match v {
    Some(x) => {
      h.write_bool(true)
      h.write_int(x)
    }
    None => h.write_bool(false)
  }
}

///|
fn hash_opt_bool(h : DigestHasher, v : Bool?) -> Unit {
  match v {
    Some(x) => {
      h.write_bool(true)
      h.write_bool(x)
    }
    None => h.write_bool(false)
  }
}

///|
fn hash_batch_op(h : DigestHasher, op : DocxBatchOp) -> Unit {
  match op {
    ReplaceParagraphText(paragraph_id~, new_text~) => {
      h.write_int(1)
      h.write_u64(paragraph_id.value())
      h.write_string(new_text)
    }
    ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
      h.write_int(2)
      h.write_u64(paragraph_id.value())
      h.write_int(start_utf16)
      h.write_int(end_utf16)
      h.write_string(new_text)
    }
    AttachAnchor(paragraph_id~, anchor~) => {
      h.write_int(3)
      h.write_u64(paragraph_id.value())
      h.write_anchor(anchor)
    }
    ReplaceCrossParagraphText(
      start_para_id~,
      start_offset~,
      end_para_id~,
      end_offset~,
      replacement~,
    ) => {
      h.write_int(4)
      h.write_u64(start_para_id.value())
      h.write_int(start_offset)
      h.write_u64(end_para_id.value())
      h.write_int(end_offset)
      h.write_string(replacement)
    }
    SetParagraphStyle(paragraph_id~, style_id~) => {
      h.write_int(5)
      h.write_u64(paragraph_id.value())
      h.write_opt_string(style_id)
    }
    SetParagraphList(paragraph_id~, num_id~, ilvl~) => {
      h.write_int(6)
      h.write_u64(paragraph_id.value())
      hash_opt_i32(h, num_id)
      hash_opt_i32(h, ilvl)
    }
    SetRunFormat(
      paragraph_id~,
      start_offset~,
      end_offset~,
      bold~,
      italic~,
      color_hex~,
    ) => {
      h.write_int(7)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      hash_opt_bool(h, bold)
      hash_opt_bool(h, italic)
      h.write_opt_string(color_hex)
    }
    InsertTableRow(table_id~, row_index~) => {
      h.write_int(8)
      h.write_u64(table_id.value())
      h.write_int(row_index)
    }
    DeleteTableRow(table_id~, row_index~) => {
      h.write_int(9)
      h.write_u64(table_id.value())
      h.write_int(row_index)
    }
    InsertTableCol(table_id~, col_index~, width_twips~) => {
      h.write_int(10)
      h.write_u64(table_id.value())
      h.write_int(col_index)
      h.write_int(width_twips)
    }
    DeleteTableCol(table_id~, col_index~) => {
      h.write_int(11)
      h.write_u64(table_id.value())
      h.write_int(col_index)
    }
    AddComment(
      paragraph_id~,
      start_offset~,
      end_offset~,
      author~,
      text~,
      date~,
      id_floor~,
    ) => {
      h.write_int(12)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      h.write_string(author)
      h.write_string(text)
      h.write_string(date)
      h.write_u64(id_floor)
    }
    DeleteComment(comment_id~, known_comment_exists~) => {
      h.write_int(13)
      h.write_string(comment_id)
      h.write_bool(known_comment_exists)
    }
    AddBookmark(paragraph_id~, start_offset~, end_offset~, name~, id_floor~) => {
      h.write_int(14)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      h.write_string(name)
      h.write_u64(id_floor)
    }
    AcceptRevision(rev_id~) => {
      h.write_int(15)
      h.write_string(rev_id)
    }
    RejectRevision(rev_id~) => {
      h.write_int(16)
      h.write_string(rev_id)
    }
  }
}

///|
fn compute_change_op_digest(change : DocumentChange) -> UInt64 {
  let h = DigestHasher::new()
  match change {
    ReplaceText(paragraph_id~, start_utf16~, end_utf16~, new_text~) => {
      h.write_int(1)
      h.write_u64(paragraph_id.value())
      h.write_int(start_utf16)
      h.write_int(end_utf16)
      h.write_string(new_text)
    }
    AttachAnchor(paragraph_id~, anchor~) => {
      h.write_int(2)
      h.write_u64(paragraph_id.value())
      h.write_anchor(anchor)
    }
    ReplaceCrossParagraphText(
      start_para_id~,
      start_offset~,
      end_para_id~,
      end_offset~,
      replacement~,
    ) => {
      h.write_int(4)
      h.write_u64(start_para_id.value())
      h.write_int(start_offset)
      h.write_u64(end_para_id.value())
      h.write_int(end_offset)
      h.write_string(replacement)
    }
    SetParagraphStyle(paragraph_id~, style_id~) => {
      h.write_int(5)
      h.write_u64(paragraph_id.value())
      h.write_opt_string(style_id)
    }
    SetParagraphList(paragraph_id~, num_id~, ilvl~) => {
      h.write_int(6)
      h.write_u64(paragraph_id.value())
      hash_opt_i32(h, num_id)
      hash_opt_i32(h, ilvl)
    }
    SetRunFormat(
      paragraph_id~,
      start_offset~,
      end_offset~,
      bold~,
      italic~,
      color_hex~,
    ) => {
      h.write_int(7)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      hash_opt_bool(h, bold)
      hash_opt_bool(h, italic)
      h.write_opt_string(color_hex)
    }
    InsertTableRow(table_id~, row_index~, id_start~) => {
      h.write_int(8)
      h.write_u64(table_id.value())
      h.write_int(row_index)
      h.write_u64(id_start)
    }
    DeleteTableRow(table_id~, row_index~) => {
      h.write_int(9)
      h.write_u64(table_id.value())
      h.write_int(row_index)
    }
    InsertTableCol(table_id~, col_index~, width_twips~, id_start~) => {
      h.write_int(10)
      h.write_u64(table_id.value())
      h.write_int(col_index)
      h.write_int(width_twips)
      h.write_u64(id_start)
    }
    DeleteTableCol(table_id~, col_index~) => {
      h.write_int(11)
      h.write_u64(table_id.value())
      h.write_int(col_index)
    }
    AddComment(
      paragraph_id~,
      start_offset~,
      end_offset~,
      author~,
      text~,
      date~,
      id_floor~,
    ) => {
      h.write_int(12)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      h.write_string(author)
      h.write_string(text)
      h.write_string(date)
      h.write_u64(id_floor)
    }
    DeleteComment(comment_id~, known_comment_exists~) => {
      h.write_int(13)
      h.write_string(comment_id)
      h.write_bool(known_comment_exists)
    }
    AddBookmark(paragraph_id~, start_offset~, end_offset~, name~, id_floor~) => {
      h.write_int(14)
      h.write_u64(paragraph_id.value())
      h.write_int(start_offset)
      h.write_int(end_offset)
      h.write_string(name)
      h.write_u64(id_floor)
    }
    AcceptRevision(rev_id~) => {
      h.write_int(15)
      h.write_string(rev_id)
    }
    RejectRevision(rev_id~) => {
      h.write_int(16)
      h.write_string(rev_id)
    }
    Batch(ops~, node_id_start~, comment_seq_start~, bookmark_seq_start~) => {
      h.write_int(3)
      h.write_u64(node_id_start)
      h.write_u64(comment_seq_start)
      h.write_u64(bookmark_seq_start)
      h.write_int(ops.length())
      for op in ops {
        hash_batch_op(h, op)
      }
    }
  }
  h.h1
}

///|
fn batch_op_touches_paragraph(
  op : DocxBatchOp,
  target_para : @base.NodeId,
) -> Bool {
  match op {
    ReplaceParagraphText(paragraph_id~, ..)
    | ReplaceText(paragraph_id~, ..)
    | AttachAnchor(paragraph_id~, ..)
    | SetParagraphStyle(paragraph_id~, ..)
    | SetParagraphList(paragraph_id~, ..)
    | SetRunFormat(paragraph_id~, ..)
    | AddComment(paragraph_id~, ..)
    | AddBookmark(paragraph_id~, ..) => paragraph_id == target_para
    ReplaceCrossParagraphText(..)
    | InsertTableRow(..)
    | DeleteTableRow(..)
    | InsertTableCol(..)
    | DeleteTableCol(..)
    | DeleteComment(..)
    | AcceptRevision(..)
    | RejectRevision(..) => true
  }
}

///|
fn change_touches_paragraph(
  change : DocumentChange,
  target_para : @base.NodeId,
) -> Bool {
  match change {
    ReplaceText(paragraph_id~, ..)
    | AttachAnchor(paragraph_id~, ..)
    | SetParagraphStyle(paragraph_id~, ..)
    | SetParagraphList(paragraph_id~, ..)
    | SetRunFormat(paragraph_id~, ..)
    | AddComment(paragraph_id~, ..)
    | AddBookmark(paragraph_id~, ..) => paragraph_id == target_para
    ReplaceCrossParagraphText(..)
    | InsertTableRow(..)
    | DeleteTableRow(..)
    | InsertTableCol(..)
    | DeleteTableCol(..)
    | DeleteComment(..)
    | AcceptRevision(..)
    | RejectRevision(..) => true
    Batch(ops~, ..) => {
      for op in ops {
        if batch_op_touches_paragraph(op, target_para) {
          return true
        }
      }
      false
    }
  }
}
