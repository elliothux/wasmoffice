//! In-process Node.js `wasm-bindgen` CPU raster host with zero `web-sys` dependency.

use serde_json::json;
use wasm_bindgen::prelude::*;

use crate::asset_store::AssetBudget;
use crate::cpu_ops::encode_rgba_png;
use crate::json_outcome::apply_outcome_json;
use crate::player::WindowedPlayer;
use crate::wosc_decode::decode_wosc_frame;

/// Stateful multi-frame WOSC v2 CPU rasterizer for Node.js runtimes.
#[wasm_bindgen]
pub struct NodeRasterHost {
    player: WindowedPlayer,
}

#[wasm_bindgen]
impl NodeRasterHost {
    #[wasm_bindgen(constructor)]
    pub fn new(width: u16, height: u16) -> NodeRasterHost {
        Self {
            player: WindowedPlayer::new(width, height),
        }
    }

    pub fn set_asset_budget(&mut self, max_image_bytes: u32, max_glyph_entries: u32) {
        let _ = self.player.set_asset_budget_with_evictions(AssetBudget {
            max_image_bytes: max_image_bytes as usize,
            max_glyph_entries: max_glyph_entries as usize,
        });
    }

    pub fn register_font_ttf(
        &mut self,
        face_id: u64,
        face_version: u64,
        ttf_bytes: &[u8],
    ) -> Result<(), JsValue> {
        self.player
            .assets
            .register_font_ttf(face_id, face_version, ttf_bytes.to_vec())
            .map_err(|e| JsValue::from_str(&e.to_string()))
    }

    pub fn register_image_rgba(
        &mut self,
        image_id: u64,
        image_version: u64,
        width: u32,
        height: u32,
        rgba: &[u8],
    ) -> Result<(), JsValue> {
        let w = u16::try_from(width).map_err(|_| JsValue::from_str("image width > u16::MAX"))?;
        let h = u16::try_from(height).map_err(|_| JsValue::from_str("image height > u16::MAX"))?;
        let _ = self
            .player
            .assets
            .register_image_rgba_with_evictions(image_id, image_version, w, h, rgba.to_vec())
            .map_err(|e| JsValue::from_str(&e.to_string()))?;
        Ok(())
    }

    /// Decode, validate, rasterize, and atomically commit a WOSC v2 frame in-process.
    /// Returns JSON with all 64-bit IDs/versions/generations serialized as decimal strings.
    pub fn apply_wosc_frame(&mut self, frame_bytes: &[u8]) -> Result<String, JsValue> {
        let frame = match decode_wosc_frame(frame_bytes) {
            Ok(f) => f,
            Err(err) => {
                self.player.assets.clear_staged_pins();
                let _ = self.player.assets.reconcile_to_pinned();
                return Ok(json!({
                    "status": "Rejected",
                    "reason": err.to_string(),
                })
                .to_string());
            }
        };
        let payload = match self.player.apply_frame(&frame) {
            Ok(outcome) => apply_outcome_json(outcome, "cpu"),
            Err(err) => json!({
                "status": "Fault",
                "reason": err.to_string(),
            }),
        };
        Ok(payload.to_string())
    }

    pub fn read_presented_rgba(&self) -> Vec<u8> {
        self.player.presented_rgba().to_vec()
    }

    pub fn encode_presented_png(&self) -> Result<Vec<u8>, JsValue> {
        encode_rgba_png(
            self.player.presented_rgba(),
            self.player.width(),
            self.player.height(),
        )
        .map_err(|e| JsValue::from_str(&e.to_string()))
    }

    pub fn presented_generation(&self) -> u64 {
        self.player.presented_generation()
    }

    pub fn presented_doc_version(&self) -> u64 {
        self.player.presented_doc_version()
    }

    pub fn resident_nodes(&self) -> u32 {
        self.player.resident_nodes() as u32
    }

    pub fn width(&self) -> u16 {
        self.player.width()
    }

    pub fn height(&self) -> u16 {
        self.player.height()
    }
}
