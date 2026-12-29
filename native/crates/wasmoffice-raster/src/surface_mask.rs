//! Budget-tracked `tiny_skia::Mask` wrapper that reserves bytes before allocation
//! and automatically releases them on `Drop`.

use std::ops::Deref;
use std::sync::{Arc, Mutex};

use tiny_skia::Mask;

use crate::budget::WorkingSetTracker;
use crate::error::RasterError;

pub struct TrackedMask {
    mask: Mask,
    tracker: Option<Arc<Mutex<WorkingSetTracker>>>,
    bytes: u64,
}

impl TrackedMask {
    pub fn new(
        width: u32,
        height: u32,
        tracker: Option<&Arc<Mutex<WorkingSetTracker>>>,
        label: &str,
    ) -> Result<Self, RasterError> {
        let bytes = u64::from(width)
            .checked_mul(u64::from(height))
            .ok_or_else(|| RasterError::LimitExceeded(format!("{label} mask size overflows")))?;
        if let Some(t) = tracker {
            t.lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(bytes, label)?;
        }
        let mask = match Mask::new(width, height) {
            Some(m) => m,
            None => {
                if let Some(t) = tracker {
                    if let Ok(mut guard) = t.lock() {
                        guard.release(bytes);
                    }
                }
                return Err(RasterError::LimitExceeded(format!(
                    "failed to allocate {label} mask {width}x{height}"
                )));
            }
        };
        Ok(Self {
            mask,
            tracker: tracker.cloned(),
            bytes,
        })
    }

    pub fn clone_from(
        existing: &Mask,
        tracker: Option<&Arc<Mutex<WorkingSetTracker>>>,
        label: &str,
    ) -> Result<Self, RasterError> {
        let bytes = u64::from(existing.width())
            .checked_mul(u64::from(existing.height()))
            .ok_or_else(|| RasterError::LimitExceeded(format!("{label} mask size overflows")))?;
        if let Some(t) = tracker {
            t.lock()
                .map_err(|_| RasterError::InvalidOperation("tracker lock poisoned".into()))?
                .reserve(bytes, label)?;
        }
        Ok(Self {
            mask: existing.clone(),
            tracker: tracker.cloned(),
            bytes,
        })
    }

    #[inline]
    pub fn as_mask(&self) -> &Mask {
        &self.mask
    }

    #[inline]
    pub fn mask_mut(&mut self) -> &mut Mask {
        &mut self.mask
    }

    #[inline]
    pub fn bytes(&self) -> u64 {
        self.bytes
    }
}

impl Deref for TrackedMask {
    type Target = Mask;

    #[inline]
    fn deref(&self) -> &Self::Target {
        &self.mask
    }
}

impl Drop for TrackedMask {
    fn drop(&mut self) {
        if self.bytes > 0 {
            if let Some(t) = &self.tracker {
                if let Ok(mut guard) = t.lock() {
                    guard.release(self.bytes);
                }
            }
            self.bytes = 0;
        }
    }
}
