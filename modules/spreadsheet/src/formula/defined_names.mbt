///|
/// OOXML `<definedName>` registry, workbook/sheet-scoped lookup (sheet scope
/// overrides workbook scope), recursive evaluation/aggregation helpers, cycle
/// detection, and structural/sheet-event maintenance.

///|
/// Metadata describing one workbook- or sheet-scoped OOXML `<definedName>`.
#derive(Debug, Eq)
pub(all) struct DefinedNameDef {
  name : String
  local_sheet_id : Int32?
  local_sheet_name : String?
  formula_text : String
}

///|
/// Construct a `DefinedNameDef` with optional sheet scope (`local_sheet_id` and
/// resolved `local_sheet_name`).
pub fn DefinedNameDef::new(
  name~ : String,
  formula_text~ : String,
  local_sheet_id~ : Int32? = None,
  local_sheet_name~ : String? = None,
) -> DefinedNameDef {
  DefinedNameDef::{ name, local_sheet_id, local_sheet_name, formula_text, }
}

///|
/// Cached entry stored inside `CalcWorkbook.defined_names`, keyed by
/// `(scope_key, name.to_lower())` where `scope_key == ""` is workbook scope.
pub struct DefinedNameEntry {
  def : DefinedNameDef
  ast : Expr?
}

///|
fn defined_name_scope_key(local_sheet_name : String?) -> String {
  match local_sheet_name {
    Some(s) => s.to_lower()
    None => ""
  }
}

///|
fn defined_name_visit_key(scope_key : String, name_lower : String) -> String {
  scope_key + "\u{0000}" + name_lower
}

///|
fn clone_defined_names_map(
  src : Map[(String, String), DefinedNameEntry],
) -> Map[(String, String), DefinedNameEntry] {
  let out : Map[(String, String), DefinedNameEntry] = Map([])
  src.each((k, v) => out[k] = v)
  out
}

///|
fn is_valid_defined_name_ident(tok : StringView) -> Bool {
  if tok.is_empty() || !is_ident_start(tok[0]) {
    return false
  }
  for i in 1..<tok.length() {
    if !is_ident_char(tok[i]) {
      return false
    }
  }
  true
}

///|
fn push_unique_visit(arr : Array[String], key : String) -> Bool {
  for item in arr {
    if item == key {
      return false
    }
  }
  arr.push(key)
  true
}

///|
/// Register or replace a `<definedName>` entry on `CalcWorkbook`.
pub fn CalcWorkbook::register_defined_name(
  self : CalcWorkbook,
  def : DefinedNameDef,
) -> Unit {
  let trimmed_name = def.name.trim().to_owned()
  if trimmed_name.is_empty() {
    return
  }
  let trimmed_expr = def.formula_text.trim().to_owned()
  let ast = if trimmed_expr.is_empty() {
    None
  } else {
    match parse_formula(trimmed_expr) {
      Ok(e) => Some(e)
      Err(_) => None
    }
  }
  let scope_key = defined_name_scope_key(def.local_sheet_name)
  let name_key = trimmed_name.to_lower()
  self.defined_names[(scope_key, name_key)] = DefinedNameEntry::{
    def: DefinedNameDef::{
      name: trimmed_name,
      local_sheet_id: def.local_sheet_id,
      local_sheet_name: def.local_sheet_name,
      formula_text: trimmed_expr,
    },
    ast,
  }
}

///|
/// Return all registered `<definedName>` definitions.
pub fn CalcWorkbook::defined_names(
  self : CalcWorkbook,
) -> Array[DefinedNameDef] {
  let out : Array[DefinedNameDef] = []
  self.defined_names.each((_, entry) => out.push(entry.def))
  out
}

///|
fn CalcWorkbook::resolve_defined_name_entry(
  self : CalcWorkbook,
  formula_sheet_id : Int32,
  name : String,
) -> ((String, String), DefinedNameEntry)? {
  let name_key = name.to_lower()
  let sheet_key = self.sheet_name_of(formula_sheet_id).to_lower()
  if !sheet_key.is_empty() {
    let scoped = (sheet_key, name_key)
    if self.defined_names.get(scoped) is Some(entry) {
      return Some((scoped, entry))
    }
  }
  let global = ("", name_key)
  match self.defined_names.get(global) {
    Some(entry) => Some((global, entry))
    None => None
  }
}

///|
fn CalcWorkbook::resolve_defined_name_by_sheet_name(
  self : CalcWorkbook,
  formula_sheet_name : String,
  name : String,
) -> ((String, String), DefinedNameEntry)? {
  let name_key = name.to_lower()
  let sheet_key = formula_sheet_name.to_lower()
  if !sheet_key.is_empty() {
    let scoped = (sheet_key, name_key)
    if self.defined_names.get(scoped) is Some(entry) {
      return Some((scoped, entry))
    }
  }
  let global = ("", name_key)
  match self.defined_names.get(global) {
    Some(entry) => Some((global, entry))
    None => None
  }
}

///|
/// Look up the effective `<definedName>` visible from `sheet_name` (sheet scope
/// overrides workbook scope).
pub fn CalcWorkbook::resolve_defined_name(
  self : CalcWorkbook,
  sheet_name : String,
  name : String,
) -> DefinedNameDef? {
  self
  .resolve_defined_name_by_sheet_name(sheet_name, name)
  .map(pair => pair.1.def)
}

///|
fn CalcWorkbook::resolve_defined_name_target_sid(
  self : CalcWorkbook,
  formula_sheet_id : Int32,
  entry : DefinedNameEntry,
) -> Int32? {
  match entry.def.local_sheet_name {
    Some(ls) => self.find_sheet_id(ls)
    None => Some(formula_sheet_id)
  }
}

///|
/// Classify a formula expression within the context of `sheet_name` so bare
/// identifiers matching registered `<definedName>`s resolve accurately.
pub fn CalcWorkbook::classify_formula_in_sheet(
  self : CalcWorkbook,
  sheet_name : String,
  expr : String,
) -> FormulaCapability {
  let ast = match parse_formula(expr) {
    Ok(e) => e
    Err(msg) => return FormulaCapability::UnresolvedDeps(msg)
  }
  let sid = self.find_sheet_id(sheet_name).unwrap_or(0)
  self.classify_formula_ast(sid, ast)
}

///|
fn CalcWorkbook::ast_uses_defined_names(
  self : CalcWorkbook,
  formula_sheet_id : Int32,
  expr : Expr,
  targets : Map[(String, String), Bool],
  visiting_names : Array[String],
) -> Bool {
  if targets.is_empty() {
    return false
  }
  match expr {
    EmptyArg
    | Number(_)
    | Text(_)
    | Bool(_)
    | Error(_)
    | CellRef(..)
    | RangeRef(..)
    | SpillRef(..)
    | StructuredRef(..) => false
    NameRef(name) => {
      guard self.resolve_defined_name_entry(formula_sheet_id, name)
        is Some((key, entry)) else {
        return false
      }
      if targets.contains(key) {
        return true
      }
      let vkey = defined_name_visit_key(key.0, key.1)
      if visiting_names.length() >= 16 ||
        !push_unique_visit(visiting_names, vkey) {
        return false
      }
      let hit = match entry.ast {
        Some(dn_ast) => {
          let next_sid = self
            .resolve_defined_name_target_sid(formula_sheet_id, entry)
            .unwrap_or(formula_sheet_id)
          self.ast_uses_defined_names(next_sid, dn_ast, targets, visiting_names)
        }
        None => false
      }
      ignore(visiting_names.pop())
      hit
    }
    RefUnion(items) => {
      for item in items {
        if self.ast_uses_defined_names(
            formula_sheet_id, item, targets, visiting_names,
          ) {
          return true
        }
      }
      false
    }
    Unary(expr~, ..) =>
      self.ast_uses_defined_names(
        formula_sheet_id, expr, targets, visiting_names,
      )
    Binary(left~, right~, ..) =>
      self.ast_uses_defined_names(
        formula_sheet_id, left, targets, visiting_names,
      ) ||
      self.ast_uses_defined_names(
        formula_sheet_id, right, targets, visiting_names,
      )
    Call(args~, ..) => {
      for arg in args {
        if self.ast_uses_defined_names(
            formula_sheet_id, arg, targets, visiting_names,
          ) {
          return true
        }
      }
      false
    }
  }
}

///|
fn CalcWorkbook::rewrite_defined_names_for_sheet_event(
  self : CalcWorkbook,
  old_name : String,
  new_name : String?,
) -> Map[(String, String), Bool] {
  let changed : Map[(String, String), Bool] = Map([])
  let next : Map[(String, String), DefinedNameEntry] = Map([])
  self.defined_names.each((key, entry) => {
    let matches_local = match entry.def.local_sheet_name {
      Some(ls) => @store.eq_sheet_name(ls, old_name)
      None => false
    }
    if matches_local && new_name is None {
      changed[key] = true
      return
    }
    let next_local = if matches_local {
      new_name
    } else {
      entry.def.local_sheet_name
    }
    let next_scope = defined_name_scope_key(next_local)
    let next_key = (next_scope, key.1)
    let (next_ast, ast_changed) = match entry.ast {
      Some(ast) => {
        let (rewritten, c) = ast.rewrite_sheet_ref(old_name, new_name)
        (Some(rewritten), c)
      }
      None => (None, false)
    }
    let next_text = if ast_changed {
      let (raw, _) = @store.rewrite_formula_sheet_refs(
        entry.def.formula_text,
        old_name,
        new_name,
      )
      raw
    } else {
      entry.def.formula_text
    }
    if matches_local || ast_changed {
      changed[next_key] = true
    }
    next[next_key] = DefinedNameEntry::{
      def: DefinedNameDef::{
        name: entry.def.name,
        local_sheet_id: entry.def.local_sheet_id,
        local_sheet_name: next_local,
        formula_text: next_text,
      },
      ast: next_ast,
    }
  })
  self.defined_names = next
  changed
}

///|
fn CalcWorkbook::shift_defined_names_for_axis(
  self : CalcWorkbook,
  sheet_name : String,
  t : AxisTransform,
) -> Array[((String, String), DefinedNameEntry)] {
  let affected : Array[((String, String), DefinedNameEntry)] = []
  let next : Map[(String, String), DefinedNameEntry] = Map([])
  self.defined_names.each((key, entry) => {
    match entry.ast {
      Some(ast) => {
        let eff_owner = entry.def.local_sheet_name.unwrap_or("")
        let (shifted, changed) = ast.transform_axis(eff_owner, sheet_name, t)
        if changed {
          affected.push((key, entry))
          let raw = shifted.to_formula_string()
          let next_text = if raw.has_prefix("=") {
            raw[1:].to_owned()
          } else {
            raw
          }
          next[key] = DefinedNameEntry::{
            def: DefinedNameDef::{
              name: entry.def.name,
              local_sheet_id: entry.def.local_sheet_id,
              local_sheet_name: entry.def.local_sheet_name,
              formula_text: next_text,
            },
            ast: Some(shifted),
          }
          return
        }
      }
      None => ()
    }
    next[key] = entry
  })
  self.defined_names = next
  affected
}

///|
/// Restore defined names captured in `AxisTransformUndoDelta` and mark
/// dependent formulas dirty so recalculation observes the reverted bounds.
pub fn CalcWorkbook::restore_defined_names(
  self : CalcWorkbook,
  entries : Array[((String, String), DefinedNameEntry)],
) -> Unit {
  if entries.is_empty() {
    return
  }
  let target_keys : Map[(String, String), Bool] = Map([])
  let affected_sheets : Map[String, Bool] = Map([])
  for pair in entries {
    let (key, entry) = pair
    self.defined_names[key] = entry
    target_keys[key] = true
    if entry.def.local_sheet_name is Some(ls) {
      affected_sheets[ls.to_lower()] = true
    }
    if entry.ast is Some(ast) {
      let refs : Array[String] = []
      collect_cross_sheet_names(
        ast,
        entry.def.local_sheet_name.unwrap_or(""),
        self.tables,
        self.defined_names,
        refs,
        [],
      )
      for s in refs {
        affected_sheets[s] = true
      }
    }
  }
  let seen : Map[CellKey, Bool] = Map([])
  let candidates : Array[CellKey] = []
  affected_sheets.each((sk, _) => {
    if self.cross_sheet_dependents.get(sk) is Some(deps) {
      deps.each((pair, _) => {
        if self.find_sheet_id(pair.0) is Some(sid) {
          let ck = CellKey::{ sheet_id: sid, row: pair.1.row, col: pair.1.col, }
          if !seen.contains(ck) {
            seen[ck] = true
            candidates.push(ck)
          }
        }
      })
    }
    if self.sheet_formula_map.get(sk) is Some(coords) {
      if self.find_sheet_id(sk) is Some(sid) {
        coords.each((c, _) => {
          let ck = CellKey::{ sheet_id: sid, row: c.row, col: c.col, }
          if !seen.contains(ck) {
            seen[ck] = true
            candidates.push(ck)
          }
        })
      }
    }
  })
  for ck in candidates {
    guard self.formulas.get(ck) is Some(fe) else { continue }
    let (base_ast, dr, dc) = self.formula_ast_of(fe)
    let inst_ast = if dr != 0 || dc != 0 {
      let (s, _) = shift_instantiated_ast(base_ast, dr, dc)
      s
    } else {
      base_ast
    }
    if self.ast_uses_defined_names(ck.sheet_id, inst_ast, target_keys, []) {
      self.mark_formula_dirty(ck, fe)
      fe.force_eval = true
    }
  }
  if self.env.mode == CalcMode::Automatic {
    ignore(self.recalculate())
  }
}

///|
fn EvalCtx::with_defined_name_scope(
  self : EvalCtx,
  name : String,
) -> (EvalCtx, Expr, String)? {
  guard self.wb.resolve_defined_name_entry(self.sheet_id, name)
    is Some((key, entry)) else {
    return None
  }
  guard entry.ast is Some(dn_ast) else { return None }
  guard self.wb.resolve_defined_name_target_sid(self.sheet_id, entry)
    is Some(target_sid) else {
    return None
  }
  let vkey = defined_name_visit_key(key.0, key.1)
  if self.visiting_names.length() >= 16 ||
    !push_unique_visit(self.visiting_names, vkey) {
    return None
  }
  let sub = EvalCtx::{
    wb: self.wb,
    sheet_id: target_sid,
    dr: 0,
    dc: 0,
    deps: self.deps,
    visiting: self.visiting,
    stats_eval: self.stats_eval,
    current_anchor: self.current_anchor,
    cancel: self.cancel,
    visiting_names: self.visiting_names,
    array_error: self.array_error,
  }
  Some((sub, dn_ast, vkey))
}

///|
fn EvalCtx::eval_defined_name_expr(self : EvalCtx, name : String) -> EvalVal {
  guard self.wb.resolve_defined_name_entry(self.sheet_id, name)
    is Some((key, entry)) else {
    return Scalar(Error("#NAME?"))
  }
  let vkey = defined_name_visit_key(key.0, key.1)
  if self.visiting_names.length() >= 16 ||
    !push_unique_visit(self.visiting_names, vkey) {
    return Scalar(Error("#REF!"))
  }
  let out = match entry.ast {
    None => Scalar(Error("#NAME?"))
    Some(dn_ast) =>
      match self.wb.resolve_defined_name_target_sid(self.sheet_id, entry) {
        None => Scalar(Error("#REF!"))
        Some(target_sid) => {
          let sub = EvalCtx::{
            wb: self.wb,
            sheet_id: target_sid,
            dr: 0,
            dc: 0,
            deps: self.deps,
            visiting: self.visiting,
            stats_eval: self.stats_eval,
            current_anchor: self.current_anchor,
            cancel: self.cancel,
            visiting_names: self.visiting_names,
            array_error: self.array_error,
          }
          let res = sub.eval_expr(dn_ast)
          if sub.array_error is Some(err) {
            self.array_error = Some(err)
          }
          res
        }
      }
  }
  ignore(self.visiting_names.pop())
  out
}

///|
fn EvalCtx::eval_defined_name_aggregate(
  self : EvalCtx,
  name : String,
  acc : Kulisch34,
  non_empty_out : Array[Int32],
) -> String? {
  match self.with_defined_name_scope(name) {
    Some((sub, dn_ast, _)) => {
      let err = sub.eval_arg_aggregate(dn_ast, acc, non_empty_out)
      if sub.array_error is Some(ae) {
        self.array_error = Some(ae)
      }
      ignore(self.visiting_names.pop())
      err
    }
    None =>
      if self.wb.resolve_defined_name_entry(self.sheet_id, name) is Some(_) {
        Some("#REF!")
      } else {
        Some("#NAME?")
      }
  }
}

///|
fn EvalCtx::eval_defined_name_count(
  self : EvalCtx,
  name : String,
) -> Result[Int32, String] {
  match self.with_defined_name_scope(name) {
    Some((sub, dn_ast, _)) => {
      let res = sub.eval_count_arg(dn_ast)
      if sub.array_error is Some(ae) {
        self.array_error = Some(ae)
      }
      ignore(self.visiting_names.pop())
      res
    }
    None =>
      if self.wb.resolve_defined_name_entry(self.sheet_id, name) is Some(_) {
        Err("#REF!")
      } else {
        Err("#NAME?")
      }
  }
}

///|
fn EvalCtx::eval_defined_name_counta(
  self : EvalCtx,
  name : String,
) -> Result[Int32, String] {
  match self.with_defined_name_scope(name) {
    Some((sub, dn_ast, _)) => {
      let res = sub.eval_counta_arg(dn_ast)
      if sub.array_error is Some(ae) {
        self.array_error = Some(ae)
      }
      ignore(self.visiting_names.pop())
      res
    }
    None =>
      if self.wb.resolve_defined_name_entry(self.sheet_id, name) is Some(_) {
        Err("#REF!")
      } else {
        Err("#NAME?")
      }
  }
}

///|
fn EvalCtx::eval_defined_name_minmax(
  self : EvalCtx,
  name : String,
  is_min : Bool,
  found : Array[Bool],
  best : Array[Double],
) -> String? {
  match self.with_defined_name_scope(name) {
    Some((sub, dn_ast, _)) => {
      let err = sub.eval_minmax_arg(dn_ast, is_min, found, best)
      if sub.array_error is Some(ae) {
        self.array_error = Some(ae)
      }
      ignore(self.visiting_names.pop())
      err
    }
    None =>
      if self.wb.resolve_defined_name_entry(self.sheet_id, name) is Some(_) {
        Some("#REF!")
      } else {
        Some("#NAME?")
      }
  }
}
