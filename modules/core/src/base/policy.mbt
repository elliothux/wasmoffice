///|
/// Explicit authorization capability checked at engine transaction boundaries.
#derive(Debug, Eq, Compare, Hash)
pub(all) enum Permission {
  Read
  EditContent
  EditStructure
  ManageResources
  ExportResources
}

///|
fn permission_bit(perm : Permission) -> UInt32 {
  match perm {
    Read => 1U
    EditContent => 2U
    EditStructure => 4U
    ManageResources => 8U
    ExportResources => 16U
  }
}

///|
const ALL_PERMISSIONS_MASK : UInt32 = 31U

///|
/// Immutable compact bitset of granted `Permission` values.
#derive(Debug, Eq, Compare, Hash)
pub struct PermissionSet(UInt32)

///|
/// Return an empty `PermissionSet` with no granted permissions.
pub fn PermissionSet::none() -> PermissionSet {
  PermissionSet(0U)
}

///|
/// Return a `PermissionSet` granting only `Read`.
pub fn PermissionSet::read_only() -> PermissionSet {
  PermissionSet(permission_bit(Read))
}

///|
/// Return a `PermissionSet` granting every defined permission.
pub fn PermissionSet::all() -> PermissionSet {
  PermissionSet(ALL_PERMISSIONS_MASK)
}

///|
/// Build a `PermissionSet` from an array view of permissions.
pub fn PermissionSet::from_array(
  perms : ArrayView[Permission],
) -> PermissionSet {
  let mut mask = 0U
  for perm in perms {
    mask = mask | permission_bit(perm)
  }
  PermissionSet(mask)
}

///|
/// Return whether the set grants no permissions.
pub fn PermissionSet::is_empty(self : PermissionSet) -> Bool {
  self.0 == 0U
}

///|
/// Return whether `perm` is granted by this set.
pub fn PermissionSet::allows(self : PermissionSet, perm : Permission) -> Bool {
  (self.0 & permission_bit(perm)) != 0U
}

///|
/// Assert that `perm` is granted, raising `PermissionDenied` otherwise.
pub fn PermissionSet::require(
  self : PermissionSet,
  perm : Permission,
  detail~ : String,
) -> Unit raise CoreError {
  if !self.allows(perm) {
    raise PermissionDenied(permission=perm, detail~)
  }
}

///|
/// Return a copy of this set with `perm` added.
pub fn PermissionSet::grant(
  self : PermissionSet,
  perm : Permission,
) -> PermissionSet {
  PermissionSet(self.0 | permission_bit(perm))
}

///|
/// Return a copy of this set with `perm` removed.
pub fn PermissionSet::without(
  self : PermissionSet,
  perm : Permission,
) -> PermissionSet {
  PermissionSet(self.0 & permission_bit(perm).lnot())
}

///|
fn check_non_negative_limit(
  kind : String,
  limit : Int32,
) -> Unit raise CoreError {
  if limit < 0 {
    raise BudgetExceeded(kind="negative_limit:\{kind}", actual=limit, limit=0)
  }
}

///|
fn check_budget_dimension(
  kind : String,
  actual : Int32,
  limit : Int32,
) -> Unit raise CoreError {
  if actual < 0 {
    raise BudgetExceeded(kind="negative_actual:\{kind}", actual~, limit=0)
  }
  if actual > limit {
    raise BudgetExceeded(kind~, actual~, limit~)
  }
}

///|
/// Explicit resource limits enforced across transactions and operations.
#derive(Debug, Eq)
pub struct Budget {
  max_ops : Int32
  max_nodes : Int32
  max_bytes : Int32
  max_resources : Int32
}

///|
/// Construct a validated `Budget` whose limits are all non-negative.
pub fn Budget::new(
  max_ops~ : Int32,
  max_nodes~ : Int32,
  max_bytes~ : Int32,
  max_resources~ : Int32,
) -> Budget raise CoreError {
  check_non_negative_limit("ops", max_ops)
  check_non_negative_limit("nodes", max_nodes)
  check_non_negative_limit("bytes", max_bytes)
  check_non_negative_limit("resources", max_resources)
  Budget::{ max_ops, max_nodes, max_bytes, max_resources, }
}

///|
/// Return the maximum allowed operation count.
pub fn Budget::max_ops(self : Budget) -> Int32 {
  self.max_ops
}

///|
/// Return the maximum allowed node count.
pub fn Budget::max_nodes(self : Budget) -> Int32 {
  self.max_nodes
}

///|
/// Return the maximum allowed byte count.
pub fn Budget::max_bytes(self : Budget) -> Int32 {
  self.max_bytes
}

///|
/// Return the maximum allowed resource count.
pub fn Budget::max_resources(self : Budget) -> Int32 {
  self.max_resources
}

///|
/// Stateless checker validating absolute usage counts against a `Budget`.
#derive(Debug, Eq)
pub struct BudgetUsage {
  budget : Budget
}

///|
/// Construct a `BudgetUsage` checker for `budget`.
pub fn BudgetUsage::new(budget : Budget) -> BudgetUsage {
  BudgetUsage::{ budget, }
}

///|
/// Return the backing `Budget`.
pub fn BudgetUsage::budget(self : BudgetUsage) -> Budget {
  self.budget
}

///|
/// Check that `actual` operations do not exceed `budget.max_ops`.
pub fn BudgetUsage::check_ops(
  self : BudgetUsage,
  actual : Int32,
) -> Unit raise CoreError {
  check_budget_dimension("ops", actual, self.budget.max_ops)
}

///|
/// Check that `actual` nodes do not exceed `budget.max_nodes`.
pub fn BudgetUsage::check_nodes(
  self : BudgetUsage,
  actual : Int32,
) -> Unit raise CoreError {
  check_budget_dimension("nodes", actual, self.budget.max_nodes)
}

///|
/// Check that `actual` bytes do not exceed `budget.max_bytes`.
pub fn BudgetUsage::check_bytes(
  self : BudgetUsage,
  actual : Int32,
) -> Unit raise CoreError {
  check_budget_dimension("bytes", actual, self.budget.max_bytes)
}

///|
/// Check that `actual` resources do not exceed `budget.max_resources`.
pub fn BudgetUsage::check_resources(
  self : BudgetUsage,
  actual : Int32,
) -> Unit raise CoreError {
  check_budget_dimension("resources", actual, self.budget.max_resources)
}

///|
/// Check all four budget dimensions in a single call.
pub fn BudgetUsage::check_all(
  self : BudgetUsage,
  ops~ : Int32,
  nodes~ : Int32,
  bytes~ : Int32,
  resources~ : Int32,
) -> Unit raise CoreError {
  self.check_ops(ops)
  self.check_nodes(nodes)
  self.check_bytes(bytes)
  self.check_resources(resources)
}

///|
/// Cooperative cancellation token shared explicitly across a caller and operation.
///
/// The first call to `cancel` records the cancellation reason and later calls
/// preserve that original reason.
#derive(Debug)
pub struct CancellationToken {
  mut cancelled : Bool
  mut reason : String?
}

///|
/// Create an active, uncancelled `CancellationToken`.
pub fn CancellationToken::new() -> CancellationToken {
  CancellationToken::{ cancelled: false, reason: None, }
}

///|
/// Mark this token as cancelled. Subsequent calls retain the first reason.
pub fn CancellationToken::cancel(
  self : CancellationToken,
  reason~ : String,
) -> Unit {
  if !self.cancelled {
    self.cancelled = true
    self.reason = Some(reason)
  }
}

///|
/// Return whether cancellation has been requested.
pub fn CancellationToken::is_cancelled(self : CancellationToken) -> Bool {
  self.cancelled
}

///|
/// Return the recorded cancellation reason, if cancelled.
pub fn CancellationToken::reason(self : CancellationToken) -> String? {
  self.reason
}

///|
/// Raise `Cancelled` if this token has been cancelled.
pub fn CancellationToken::check(
  self : CancellationToken,
) -> Unit raise CoreError {
  if self.cancelled {
    let reason = match self.reason {
      Some(r) => r
      None => "cancelled"
    }
    raise Cancelled(reason~)
  }
}
