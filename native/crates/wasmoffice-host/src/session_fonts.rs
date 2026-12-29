//! ABI 20 font control methods and lock-free-I/O Pull loop driver for `Session`.

use std::collections::HashMap;
use std::path::Path;
use std::sync::Arc;

use serde_json::{json, Value};

use crate::error::{CancelToken, HostError};
use crate::fonts::{load_font_pack, FontCommitPhase, FontPackSource, FontPendingEnvelope, FontPendingRequestItem};
use crate::protocol::{
    CancelFontOperationResult, FontSnapshotResult, SetFontCatalogRequest, SetFontCatalogResult,
    SetFontPolicyRequest, SupplyFontResourceRequest, SupplyFontResourceResult,
};
use crate::session::{CallOutcome, Session, SessionInner};

const MAX_CONFIGURED_FETCH_ROUNDS: usize = 64;

struct PendingOpGuard<'a> {
    session: &'a Session,
    operation_id: Option<i32>,
}

impl<'a> PendingOpGuard<'a> {
    fn new(session: &'a Session, operation_id: i32) -> Self {
        Self {
            session,
            operation_id: Some(operation_id),
        }
    }

    fn set(&mut self, operation_id: i32) {
        self.operation_id = Some(operation_id);
    }

    fn disarm(&mut self) {
        self.operation_id = None;
    }
}

impl Drop for PendingOpGuard<'_> {
    fn drop(&mut self) {
        if let Some(op_id) = self.operation_id.take() {
            let _ = self.session.cancel_font_operation(op_id);
        }
    }
}

fn fetch_pending_resource(
    packs: &HashMap<String, Arc<FontPackSource>>,
    item: &FontPendingRequestItem,
) -> Result<Vec<u8>, String> {
    let Some(pack) = packs.get(&item.source_key) else {
        return Err("font-source-not-registered".to_string());
    };
    let fetched = match (item.offset, item.length) {
        (Some(offset), Some(length)) => pack.read_range(&item.file_id, offset, length),
        (None, None) => pack.read_file(&item.file_id),
        _ => return Err("invalid-font-range".to_string()),
    };
    fetched.map_err(|err| {
        if err.code == "woff2-decoder-unavailable" {
            err.code
        } else {
            err.message
        }
    })
}

fn supply_request_json(request: &SupplyFontResourceRequest) -> Value {
    let mut req = json!({
        "operation": "supplyFontResource",
        "operationId": request.operation_id,
        "requestId": request.request_id,
        "status": request.status,
    });
    if request.bytes.is_some() {
        req["bytes"] = json!(0);
    }
    if let Some(reason) = &request.reason {
        req["reason"] = Value::String(reason.clone());
    }
    req
}

impl Session {
    /// Register a `fonts.manifest.json` catalog source on the MoonBit runtime.
    pub fn set_font_catalog(
        &self,
        request: &SetFontCatalogRequest,
    ) -> Result<SetFontCatalogResult, HostError> {
        let mut req = json!({
            "operation": "setFontCatalog",
            "sourceKey": request.source_key,
            "kind": request.kind,
            "manifestJson": request.manifest_json,
        });
        if let Some(trust) = &request.trust {
            req["trust"] = Value::String(trust.clone());
        }
        let mut inner = self.lock_inner()?;
        let val = inner.call_control_json(&req, &[])?;
        inner.bump_font_generation();
        serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize setFontCatalog result: {e}"),
            )
        })
    }

    /// Update the active session font policy and/or elastic budget overrides.
    pub fn set_font_policy(
        &self,
        request: &SetFontPolicyRequest,
    ) -> Result<FontSnapshotResult, HostError> {
        let mut req = serde_json::to_value(request).map_err(|e| {
            HostError::internal(
                "request-serialize",
                format!("Failed to serialize setFontPolicy request: {e}"),
            )
        })?;
        if let Some(obj) = req.as_object_mut() {
            obj.insert("operation".to_string(), Value::String("setFontPolicy".to_string()));
        }
        let mut inner = self.lock_inner()?;
        let val = inner.call_control_json(&req, &[])?;
        if let Some(rounds) = request
            .budget
            .as_ref()
            .and_then(|b| b.max_fetch_rounds_per_stage)
            .filter(|&n| n >= 1)
        {
            inner.set_max_fetch_rounds((rounds as usize).min(MAX_CONFIGURED_FETCH_ROUNDS));
        }
        inner.bump_font_generation();
        serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize setFontPolicy result: {e}"),
            )
        })
    }

    /// Query the current session font catalog and residency snapshot.
    pub fn get_font_snapshot(&self) -> Result<FontSnapshotResult, HostError> {
        let req = json!({ "operation": "getFontSnapshot" });
        let mut inner = self.lock_inner()?;
        let val = inner.call_control_json(&req, &[])?;
        serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize getFontSnapshot result: {e}"),
            )
        })
    }

    /// Supply fetched bytes or an `"unavailable"` status for a single pending Pull request.
    pub fn supply_font_resource(
        &self,
        request: &SupplyFontResourceRequest,
    ) -> Result<SupplyFontResourceResult, HostError> {
        let req = supply_request_json(request);
        let mut inner = self.lock_inner()?;
        let val = match &request.bytes {
            Some(att) => inner.call_control_json(&req, &[att.as_slice()])?,
            None => inner.call_control_json(&req, &[])?,
        };
        if request.status == "supplied" {
            inner.bump_font_generation();
        }
        serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize supplyFontResource result: {e}"),
            )
        })
    }

    /// Resume a suspended Pull operation. Returns `{"pending": ...}` if another round is required.
    pub fn resume_font_operation(&self, operation_id: i32) -> Result<Value, HostError> {
        let req = json!({
            "operation": "resumeFontOperation",
            "operationId": operation_id,
        });
        let mut inner = self.lock_inner()?;
        match inner.call_raw_outcome(&req, &[])? {
            CallOutcome::Value(val) => Ok(val),
            CallOutcome::Pending(pending) => {
                let pending_val = serde_json::to_value(pending).map_err(|e| {
                    HostError::internal(
                        "response-serialize",
                        format!("Failed to encode pending envelope: {e}"),
                    )
                })?;
                Ok(json!({ "pending": pending_val }))
            }
        }
    }

    /// Cancel an active Pull operation on the MoonBit runtime.
    pub fn cancel_font_operation(
        &self,
        operation_id: i32,
    ) -> Result<CancelFontOperationResult, HostError> {
        let req = json!({
            "operation": "cancelFontOperation",
            "operationId": operation_id,
        });
        let mut inner = self.lock_inner()?;
        let val = inner.call_control_json(&req, &[])?;
        serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize cancelFontOperation result: {e}"),
            )
        })
    }

    /// Register a validated `FontPackSource` with MoonBit and keep it available for Pull fetches.
    pub fn register_font_pack(&self, pack: FontPackSource) -> Result<SetFontCatalogResult, HostError> {
        let mut req = json!({
            "operation": "setFontCatalog",
            "sourceKey": pack.source_key,
            "kind": pack.kind,
            "manifestJson": pack.manifest_json,
        });
        if let Some(trust) = &pack.trust {
            req["trust"] = Value::String(trust.clone());
        }
        let mut inner = self.lock_inner()?;
        let val = inner.call_control_json(&req, &[])?;
        let result: SetFontCatalogResult = serde_json::from_value(val).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize setFontCatalog result: {e}"),
            )
        })?;
        inner.insert_font_pack(result.source_key.clone(), Arc::new(pack));
        inner.bump_font_generation();
        Ok(result)
    }

    /// Load a v1 `fonts.manifest.json` pack directory and register it on this session.
    pub fn load_font_pack(&self, dir: &Path) -> Result<FontPackSource, HostError> {
        let pack = load_font_pack(dir, None, "local-pack", None)?;
        self.register_font_pack(pack.clone())?;
        Ok(pack)
    }

    /// Execute a business request and drive ABI 20 Pull rounds without holding the session lock
    /// across disk I/O. Optionally consumes `slot_field` atomically with the final response.
    pub(crate) fn drive_pull_call(
        &self,
        initial: FontPendingEnvelope,
        slot_field: Option<&str>,
        optional_slot: bool,
        context: &str,
        cancel: Option<&CancelToken>,
    ) -> Result<(Value, Option<Vec<u8>>), HostError> {
        let (packs, max_rounds) = {
            let inner = self.lock_inner()?;
            (inner.font_packs_snapshot(), inner.max_fetch_rounds())
        };
        let mut pre_rounds: usize = 0;
        let mut post_rounds: usize = 0;
        let mut current = initial;
        let mut guard = PendingOpGuard::new(self, current.operation_id);

        loop {
            let stage_rounds = match current.commit_phase {
                FontCommitPhase::PreCommit => {
                    pre_rounds += 1;
                    pre_rounds
                }
                FontCommitPhase::PostCommitView => {
                    post_rounds += 1;
                    post_rounds
                }
            };
            if stage_rounds > max_rounds {
                return Err(HostError::budget(
                    "font-budget-exceeded",
                    format!(
                        "Font pull exceeded maxFetchRoundsPerStage ({max_rounds}) in {}",
                        current.commit_phase.as_str()
                    ),
                ));
            }

            // Perform all disk reads and SHA-256 checks strictly outside the session mutex.
            for item in &current.requests {
                if let Some(tok) = cancel {
                    tok.check()?;
                }
                let (supply_req, bytes) = match fetch_pending_resource(&packs, item) {
                    Ok(data) => (
                        json!({
                            "operation": "supplyFontResource",
                            "operationId": current.operation_id,
                            "requestId": item.request_id,
                            "status": "supplied",
                            "bytes": 0,
                        }),
                        Some(data),
                    ),
                    Err(reason) => (
                        json!({
                            "operation": "supplyFontResource",
                            "operationId": current.operation_id,
                            "requestId": item.request_id,
                            "status": "unavailable",
                            "reason": reason,
                        }),
                        None,
                    ),
                };
                if let Some(tok) = cancel {
                    tok.check()?;
                }
                let mut inner = self.lock_inner()?;
                match bytes.as_deref() {
                    Some(data) => {
                        inner.call_control_json(&supply_req, &[data])?;
                        inner.bump_font_generation();
                    }
                    None => {
                        inner.call_control_json(&supply_req, &[])?;
                    }
                }
            }

            if let Some(tok) = cancel {
                tok.check()?;
            }
            let resume_req = json!({
                "operation": "resumeFontOperation",
                "operationId": current.operation_id,
            });
            let mut inner = self.lock_inner()?;
            match inner.call_raw_outcome(&resume_req, &[]) {
                Ok(CallOutcome::Value(val)) => {
                    guard.disarm();
                    let bytes = match slot_field {
                        None => None,
                        Some(field) => {
                            if optional_slot
                                && matches!(val.get(field), None | Some(Value::Null))
                            {
                                None
                            } else {
                                let slot =
                                    SessionInner::extract_output_slot(&val, field, context)?;
                                Some(inner.take_required_output(slot, context)?)
                            }
                        }
                    };
                    return Ok((val, bytes));
                }
                Ok(CallOutcome::Pending(next)) => {
                    guard.set(next.operation_id);
                    current = next;
                }
                Err(err) => {
                    return Err(err);
                }
            }
        }
    }
}
