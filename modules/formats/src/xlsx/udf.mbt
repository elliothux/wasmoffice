///|
pub const UdfHardMaxFunctions : Int32 = 256

///|
pub const UdfDefaultMaxFunctions : Int32 = 128

///|
pub const UdfHardMaxCallsPerRound : Int32 = 1024

///|
pub const UdfDefaultMaxCallsPerRound : Int32 = 512

///|
pub const UdfHardMaxInputCells : Int32 = 65536

///|
pub const UdfDefaultMaxInputCells : Int32 = 16384

///|
pub const UdfHardMaxResultMatrixCells : Int32 = 65536

///|
pub const UdfDefaultMaxResultMatrixCells : Int32 = 16384

///|
pub const UdfHardMaxPendingBytes : Int32 = 8388608

///|
pub const UdfDefaultMaxPendingBytes : Int32 = 4194304

///|
pub const UdfHardMaxReplayInputs : Int32 = 2048

///|
pub const UdfMaxIdentifierUnits : Int32 = 128

///|
pub const UdfMaxVersionUnits : Int32 = 64

///|
pub const UdfMaxDescriptionUnits : Int32 = 1024

///|
pub const UdfMaxScopeUnits : Int32 = 256

///|
pub const UdfMaxParams : Int32 = 64

///|
pub const UdfMaxRounds : Int32 = 64

///|
#derive(Eq, ToJson)
pub(all) struct UdfBudgets {
  maxFunctions : Int32
  maxCallsPerRound : Int32
  maxInputCells : Int32
  maxResultMatrixCells : Int32
  maxPendingBytes : Int32
}

///|
pub extend UdfBudgets with Eq::{equal, not_equal}

///|
pub extend UdfBudgets with ToJson::{to_json}

///|
pub fn UdfBudgets::default() -> UdfBudgets {
  {
    maxFunctions: UdfDefaultMaxFunctions,
    maxCallsPerRound: UdfDefaultMaxCallsPerRound,
    maxInputCells: UdfDefaultMaxInputCells,
    maxResultMatrixCells: UdfDefaultMaxResultMatrixCells,
    maxPendingBytes: UdfDefaultMaxPendingBytes,
  }
}

///|
fn UdfBudgets::validate(self : UdfBudgets) -> Unit raise @failure.Failure {
  guard self.maxFunctions >= 1 && self.maxFunctions <= UdfHardMaxFunctions else {
    @failure.reject(
      "limit-exceeded",
      "UDF maxFunctions must be within 1..\{UdfHardMaxFunctions}",
    )
  }
  guard self.maxCallsPerRound >= 1 &&
    self.maxCallsPerRound <= UdfHardMaxCallsPerRound else {
    @failure.reject(
      "limit-exceeded",
      "UDF maxCallsPerRound must be within 1..\{UdfHardMaxCallsPerRound}",
    )
  }
  guard self.maxInputCells >= 1 && self.maxInputCells <= UdfHardMaxInputCells else {
    @failure.reject(
      "limit-exceeded",
      "UDF maxInputCells must be within 1..\{UdfHardMaxInputCells}",
    )
  }
  guard self.maxResultMatrixCells >= 1 &&
    self.maxResultMatrixCells <= UdfHardMaxResultMatrixCells else {
    @failure.reject(
      "limit-exceeded",
      "UDF maxResultMatrixCells must be within 1..\{UdfHardMaxResultMatrixCells}",
    )
  }
  guard self.maxPendingBytes >= 1 &&
    self.maxPendingBytes <= UdfHardMaxPendingBytes else {
    @failure.reject(
      "limit-exceeded",
      "UDF maxPendingBytes must be within 1..\{UdfHardMaxPendingBytes}",
    )
  }
}

///|
#derive(Eq, ToJson)
pub(all) struct UdfCachePolicy {
  allowPersistentCache : Bool
  modelConfigHash : String
  permissionScope : String
  budgets : UdfBudgets
}

///|
pub extend UdfCachePolicy with Eq::{equal, not_equal}

///|
pub extend UdfCachePolicy with ToJson::{to_json}

///|
pub fn UdfCachePolicy::default() -> UdfCachePolicy {
  {
    allowPersistentCache: false,
    modelConfigHash: "",
    permissionScope: "",
    budgets: UdfBudgets::default(),
  }
}

///|
#derive(Eq, ToJson)
pub(all) struct UdfParamSpec {
  name : String
  description : String
  optional : Bool
  acceptRange : Bool
}

///|
pub extend UdfParamSpec with Eq::{equal, not_equal}

///|
pub extend UdfParamSpec with ToJson::{to_json}

///|
#derive(Eq)
pub(all) enum UdfReturnKind {
  ScalarReturn
  MatrixReturn
  AnyReturn
}

///|
pub extend UdfReturnKind with Eq::{equal, not_equal}

///|
pub fn UdfReturnKind::parse(
  text : String,
) -> UdfReturnKind raise @failure.Failure {
  match text {
    "scalar" => ScalarReturn
    "matrix" => MatrixReturn
    "any" => AnyReturn
    _ =>
      @failure.reject(
        "invalid-operation",
        "UDF returnKind must be scalar, matrix, or any: " + text,
      )
  }
}

///|
pub fn UdfReturnKind::as_string(self : UdfReturnKind) -> String {
  match self {
    ScalarReturn => "scalar"
    MatrixReturn => "matrix"
    AnyReturn => "any"
  }
}

///|
pub impl ToJson for UdfReturnKind with fn to_json(self) {
  Json(self.as_string())
}

///|
pub extend UdfReturnKind with ToJson::{to_json}

///|
#derive(Eq)
pub(all) struct UdfFunctionSpec {
  format : String
  ns : String
  name : String
  version : String
  minArgs : Int32
  maxArgs : Int32
  variadic : Bool
  acceptRanges : Bool
  returnKind : UdfReturnKind
  is_volatile : Bool
  allowPersistentCache : Bool
  hasImplementation : Bool
  description : String
  params : Array[UdfParamSpec]
}

///|
pub extend UdfFunctionSpec with Eq::{equal, not_equal}

///|
pub fn UdfFunctionSpec::qualified_name(self : UdfFunctionSpec) -> String {
  self.ns + "." + self.name
}

///|
pub fn UdfFunctionSpec::qualified_upper(self : UdfFunctionSpec) -> String {
  self.qualified_name().to_upper()
}

///|
pub fn UdfFunctionSpec::short_upper(self : UdfFunctionSpec) -> String {
  self.name.to_upper()
}

///|
fn UdfFunctionSpec::to_json_info(self : UdfFunctionSpec) -> Json {
  {
    "format": self.format,
    "namespace": self.ns,
    "name": self.name,
    "qualifiedName": self.qualified_name(),
    "version": self.version,
    "minArgs": self.minArgs,
    "maxArgs": self.maxArgs,
    "variadic": self.variadic,
    "acceptRanges": self.acceptRanges,
    "returnKind": self.returnKind.as_string(),
    "volatile": self.is_volatile,
    "allowPersistentCache": self.allowPersistentCache,
    "description": self.description,
    "params": Json(self.params),
  }
}

///|
fn UdfFunctionSpec::arity_valid(self : UdfFunctionSpec, count : Int32) -> Bool {
  count >= self.minArgs && count <= self.maxArgs
}

///|
fn UdfFunctionSpec::to_signature(self : UdfFunctionSpec) -> FormulaSignature {
  let parameters : Array[String] = []
  if !self.params.is_empty() {
    for param in self.params {
      parameters.push(
        if param.optional {
          "[" + param.name + "]"
        } else {
          param.name
        },
      )
    }
  } else {
    let shown = self.maxArgs.min(16)
    for i in 0..<shown {
      let label = "arg\{i + 1}"
      parameters.push(if i >= self.minArgs { "[" + label + "]" } else { label })
    }
  }
  if self.variadic {
    parameters.push("…")
  }
  { name: self.name.to_upper(), parameters, }
}

///|
#derive(Eq)
pub(all) enum UdfArg {
  ScalarArg(Value)
  MatrixArg(Int32, Int32, Array[Value])
}

///|
pub extend UdfArg with Eq::{equal, not_equal}

///|
#derive(Eq)
pub(all) enum UdfResultValue {
  ScalarResult(Value)
  MatrixResult(Array[Array[Value]])
}

///|
pub extend UdfResultValue with Eq::{equal, not_equal}

///|
pub(all) struct UdfCallResultEntry {
  callId : String
  result : UdfResultValue
}

///|
pub(all) struct UdfReplayEntry {
  callId : String?
  cacheKey : String?
  result : UdfResultValue
}

///|
priv struct UdfPendingCall {
  call_id : String
  ns : String
  name : String
  qualified_upper : String
  version : String
  origin_cell : String
  sheet_id : String
  args : Array[UdfArg]
  is_volatile : Bool
  allow_persistent_cache : Bool
  return_kind : UdfReturnKind
  cache_key : String
  deps_hash : String
}

///|
fn UdfPendingCall::to_wire_json(self : UdfPendingCall) -> Json {
  {
    "callId": self.call_id,
    "namespace": self.ns,
    "name": self.name,
    "version": self.version,
    "originCell": self.origin_cell,
    "sheetId": self.sheet_id,
    "args": Json::array(self.args.map(udf_arg_to_json)),
    "volatile": self.is_volatile,
    "cacheKey": self.cache_key,
  }
}

///|
priv struct UdfValueCacheEntry {
  qualified_upper : String
  version : String
  deps_hash : String
  model_config_hash : String
  permission_scope : String
  result : FormulaValue
}

///|
priv struct UdfCellCacheEntry {
  formula_source : String
  deps_hash : String
  model_config_hash : String
  permission_scope : String
  functions : Array[(String, String, Bool, Bool)]
  is_volatile : Bool
  allow_persistent_cache : Bool
  top_value : Value
  uncalculated : Bool
}

///|
priv struct UdfRegistry {
  by_qualified : Map[String, UdfFunctionSpec]
  by_short : Map[String, String]
}

///|
fn UdfRegistry::new() -> UdfRegistry {
  { by_qualified: Map([]), by_short: Map([]), }
}

///|
fn UdfRegistry::is_empty(self : UdfRegistry) -> Bool {
  self.by_qualified.is_empty()
}

///|
fn UdfRegistry::copy(self : UdfRegistry) -> UdfRegistry {
  { by_qualified: self.by_qualified.copy(), by_short: self.by_short.copy(), }
}

///|
fn udf_lookup_key(raw : String) -> String {
  let upper = raw.to_upper()
  upper.strip_prefix("_XLFN.").map(s => s.to_owned()).unwrap_or(upper)
}

///|
fn UdfRegistry::lookup(
  self : UdfRegistry,
  raw_name : String,
) -> UdfFunctionSpec? {
  if self.by_qualified.is_empty() {
    return None
  }
  let key = udf_lookup_key(raw_name)
  if self.by_qualified.get(key) is Some(spec) {
    return Some(spec)
  }
  match self.by_short.get(key) {
    Some(qualified) => self.by_qualified.get(qualified)
    None => None
  }
}

///|
fn UdfRegistry::signatures(
  self : UdfRegistry,
) -> Array[(UdfFunctionSpec, FormulaSignature)] {
  let out : Array[(UdfFunctionSpec, FormulaSignature)] = []
  let keys = self.by_qualified.keys().to_array()
  keys.sort()
  for key in keys {
    let spec = self.by_qualified[key]
    out.push((spec, spec.to_signature()))
  }
  out
}

///|
priv struct UdfState {
  registry : UdfRegistry
  mut policy : UdfCachePolicy
  mut registry_epoch : Int32
  mut policy_epoch : Int32
  mut next_generation : Int32
  session_id : String
  value_cache : Map[String, UdfValueCacheEntry]
  cell_cache : Map[(String, Address), UdfCellCacheEntry]
  mut pending : PendingUdfCalculation?
}

///|
fn UdfState::new(session_id : String) -> UdfState {
  {
    registry: UdfRegistry::new(),
    policy: UdfCachePolicy::default(),
    registry_epoch: 0,
    policy_epoch: 0,
    next_generation: 0,
    session_id,
    value_cache: Map([]),
    cell_cache: Map([]),
    pending: None,
  }
}

///|
fn UdfState::clone_for_candidate(self : UdfState) -> UdfState {
  {
    registry: self.registry.copy(),
    policy: self.policy,
    registry_epoch: self.registry_epoch,
    policy_epoch: self.policy_epoch,
    next_generation: self.next_generation,
    session_id: self.session_id,
    value_cache: self.value_cache.copy(),
    cell_cache: self.cell_cache.copy(),
    pending: None,
  }
}

///|
fn UdfState::clear(self : UdfState) -> Unit {
  self.registry.by_qualified.clear()
  self.registry.by_short.clear()
  self.value_cache.clear()
  self.cell_cache.clear()
  self.pending = None
}

///|
fn Session::udf_list_json(self : Session, ns~ : String? = None) -> Json {
  let keys = self.udf.registry.by_qualified.keys().to_array()
  keys.sort()
  let target = ns.map(v => v.to_upper())
  let items : Array[Json] = []
  for key in keys {
    let spec = self.udf.registry.by_qualified[key]
    if target is Some(wanted) && spec.ns.to_upper() != wanted {
      continue
    }
    items.push(spec.to_json_info())
  }
  {
    "registryEpoch": self.udf.registry_epoch,
    "functions": Json::array(items),
    "policy": ToJson::to_json(self.udf.policy),
  }
}

///|
fn Session::refresh_udf_read_only(self : Session) -> Unit {
  if !self.read_only.has_prefix("Unsupported function: ") ||
    self.workbook.nodes()[0].uri == strict_spreadsheet_uri {
    return
  }
  let missing_name = self.read_only
    .strip_prefix("Unsupported function: ")
    .map(s => s.to_owned())
    .unwrap_or("")
  if self.udf.registry.lookup(missing_name) is None {
    return
  }
  // Verify no other unregistered functions remain before lifting read-only mode.
  let work = self.formula_work()
  for index, sheet in self.sheets {
    if sheet.deferred || self.sheet_blocks_partial(sheet.id) {
      return
    }
    for cell in sheet.cells.values() {
      guard cell.formula is Some(source) else { continue }
      let expr = parse_formula(source) catch { _ => return }
      let deps : Array[Dependency] = []
      let uncomputed : Ref[String?] = Ref(None)
      expr.dependencies(
        self.sheets,
        index,
        work,
        deps,
        0,
        uncomputed=Some(uncomputed),
      ) catch {
        @failure.Failure(message~, ..) => {
          self.read_only = message
          return
        }
      }
      if uncomputed.val is Some(reason) {
        self.read_only = reason
        return
      }
    }
  }
  self.read_only = ""
}

///|
pub fn Session::has_registered_udfs(self : Session) -> Bool {
  !self.udf.registry.is_empty()
}

///|
/// Register structured XLSX custom functions atomically with collision and budget checks.
pub fn Session::register_functions(
  self : Session,
  specs : Array[UdfFunctionSpec],
  revision~ : Int32? = None,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check_revision(rev, complete=false)
  } else {
    self.check()
  }
  let candidate = self.udf.registry.copy()
  let max_fn = self.udf.policy.budgets.maxFunctions
  for spec in specs {
    udf_validate_spec(spec)
    let qualified = spec.qualified_upper()
    let short = spec.short_upper()
    guard !candidate.by_qualified.contains(qualified) else {
      @failure.reject(
        "invalid-operation",
        "UDF is already registered: " + spec.qualified_name(),
      )
    }
    guard !candidate.by_short.contains(short) else {
      let existing = candidate.by_short[short]
      @failure.reject(
        "invalid-operation",
        "UDF name collides with registered function " + existing,
      )
    }
    guard !candidate.by_qualified.contains(short) else {
      @failure.reject(
        "invalid-operation",
        "UDF name collides with registered qualified name: " + spec.name,
      )
    }
    guard !candidate.by_short.contains(qualified) else {
      @failure.reject(
        "invalid-operation",
        "UDF qualified name collides with registered function: " +
        spec.qualified_name(),
      )
    }
    guard candidate.by_qualified.length() < max_fn else {
      @failure.reject(
        "limit-exceeded", "Registered UDF count exceeds maxFunctions budget",
      )
    }
    candidate.by_qualified[qualified] = spec
    candidate.by_short[short] = qualified
  }
  self.udf.registry.by_qualified.clear()
  self.udf.registry.by_short.clear()
  for k, v in candidate.by_qualified {
    self.udf.registry.by_qualified[k] = v
  }
  for k, v in candidate.by_short {
    self.udf.registry.by_short[k] = v
  }
  self.udf.registry_epoch += 1
  self.udf.pending = None
  self.refresh_udf_read_only()
  self.udf_list_json()
}

///|
/// Unregister custom functions by namespace, explicit names, or all functions.
pub fn Session::unregister_functions(
  self : Session,
  ns~ : String? = None,
  names~ : Array[String]? = None,
  all~ : Bool = false,
  revision~ : Int32? = None,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check_revision(rev, complete=false)
  } else {
    self.check()
  }
  let remove_keys : Array[String] = []
  if all {
    for key in self.udf.registry.by_qualified.keys() {
      remove_keys.push(key)
    }
  } else if names is Some(list) {
    let ns_upper = ns.map(v => v.to_upper())
    for raw in list {
      let key = udf_lookup_key(raw)
      let qualified = match ns_upper {
        Some(prefix) =>
          if key.contains(".") && self.udf.registry.by_qualified.contains(key) {
            key
          } else {
            prefix + "." + key
          }
        None =>
          if self.udf.registry.by_qualified.contains(key) {
            key
          } else {
            self.udf.registry.by_short.get(key).unwrap_or(key)
          }
      }
      if self.udf.registry.by_qualified.contains(qualified) &&
        !remove_keys.contains(qualified) {
        remove_keys.push(qualified)
      }
    }
  } else if ns is Some(prefix) {
    let ns_upper = prefix.to_upper()
    for key, spec in self.udf.registry.by_qualified {
      if spec.ns.to_upper() == ns_upper {
        remove_keys.push(key)
      }
    }
  } else {
    @failure.reject(
      "invalid-operation", "Specify all, namespace, or names to unregister UDFs",
    )
  }
  if !remove_keys.is_empty() {
    for key in remove_keys {
      if self.udf.registry.by_qualified.get(key) is Some(spec) {
        self.udf.registry.by_qualified.remove(key)
        self.udf.registry.by_short.remove(spec.short_upper())
      }
    }
    self.udf.registry_epoch += 1
    self.udf.pending = None
  }
  self.udf_list_json()
}

///|
/// List registered XLSX custom functions and active cache policy.
pub fn Session::list_functions(
  self : Session,
  ns~ : String? = None,
  revision~ : Int32? = None,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check_revision(rev, complete=false)
  } else {
    self.check()
  }
  self.udf_list_json(ns~)
}

///|
/// Update host UDF cache policy, invalidation context, and runtime budgets.
pub fn Session::set_udf_cache_policy(
  self : Session,
  allow_persistent_cache~ : Bool? = None,
  model_config_hash~ : String? = None,
  permission_scope~ : String? = None,
  budgets~ : UdfBudgets? = None,
  revision~ : Int32? = None,
) -> Json raise @failure.Failure {
  if revision is Some(rev) {
    self.check_revision(rev, complete=false)
  } else {
    self.check()
  }
  let next_budgets = match budgets {
    Some(b) => {
      b.validate()
      guard self.udf.registry.by_qualified.length() <= b.maxFunctions else {
        @failure.reject(
          "limit-exceeded", "Existing UDF registrations exceed new maxFunctions budget",
        )
      }
      b
    }
    None => self.udf.policy.budgets
  }
  let next_model = model_config_hash.unwrap_or(self.udf.policy.modelConfigHash)
  let next_scope = permission_scope.unwrap_or(self.udf.policy.permissionScope)
  guard next_model.length() <= UdfMaxScopeUnits &&
    !udf_has_control_char(next_model) else {
    @failure.reject(
      "invalid-operation", "UDF modelConfigHash exceeds limit or contains control characters",
    )
  }
  guard next_scope.length() <= UdfMaxScopeUnits &&
    !udf_has_control_char(next_scope) else {
    @failure.reject(
      "invalid-operation", "UDF permissionScope exceeds limit or contains control characters",
    )
  }
  let next_policy : UdfCachePolicy = {
    allowPersistentCache: allow_persistent_cache.unwrap_or(
      self.udf.policy.allowPersistentCache,
    ),
    modelConfigHash: next_model,
    permissionScope: next_scope,
    budgets: next_budgets,
  }
  if next_policy != self.udf.policy {
    self.udf.policy = next_policy
    self.udf.policy_epoch += 1
    self.udf.pending = None
  }
  ToJson::to_json(self.udf.policy)
}
