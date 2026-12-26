//! Pure-`std` foreground viewport state owning selection, caret, local drag
//! preview (single commit on release), zoom/DPR caret scaling, and IME
//! composition state suitable for a GPUI `Render` + `EntityInputHandler` view.

pub use crate::geometry::*;

const IDENTITY_MATRIX: AffineMatrix = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];

/// Active local drag overlay updated on every pointer move without hitting the worker.
#[derive(Clone, Debug, PartialEq)]
pub struct DragPreviewState {
    pub object_id: String,
    pub page: u32,
    pub revision: i64,
    pub start_x: f64,
    pub start_y: f64,
    pub dx: f64,
    pub dy: f64,
    pub base_transform: AffineMatrix,
    pub preview_transform: AffineMatrix,
}

#[derive(Clone, Debug, PartialEq)]
pub struct SelectionRange {
    pub anchor: CaretHit,
    pub focus: CaretHit,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ImeCompositionState {
    pub preedit: String,
    pub cursor_utf16: usize,
    pub replace_range: Option<(i64, i64)>,
    pub candidate_rect_screen: GeometryRect,
}

/// Single command emitted from the foreground viewport to the background worker.
#[derive(Clone, Debug, PartialEq)]
pub enum ViewportCommand {
    CommitObjectDrag {
        revision: i64,
        page: u32,
        object_id: String,
        dx: f64,
        dy: f64,
        final_transform: AffineMatrix,
    },
    CommitText {
        revision: i64,
        page: u32,
        paragraph: i32,
        offset: i64,
        replace_range: Option<(i64, i64)>,
        text: String,
    },
}

/// Foreground viewport state intended to live on the GPUI UI thread.
#[derive(Clone, Debug, Default)]
pub struct ViewportState {
    pub transform: ViewportTransform,
    pub geometry: PageGeometryCache,
    pub active_caret: Option<CaretHit>,
    pub selection: Option<SelectionRange>,
    pub selected_object_id: Option<String>,
    pub drag_preview: Option<DragPreviewState>,
    pub ime: Option<ImeCompositionState>,
    move_events_during_drag: u64,
    commands_emitted_during_drag: u64,
}

impl ViewportState {
    pub fn new(transform: ViewportTransform) -> Self {
        Self {
            transform,
            ..Self::default()
        }
    }

    pub fn set_zoom(&mut self, zoom: f64) -> Result<(), String> {
        if !zoom.is_finite() || zoom <= 0.0 {
            return Err(format!("invalid zoom: {zoom}"));
        }
        self.transform.zoom = zoom;
        if let Some(preedit) = self.ime.as_ref().map(|ime| ime.preedit.clone()) {
            let rect = self.compute_candidate_rect_screen(&preedit)?;
            if let Some(ref mut ime) = self.ime {
                ime.candidate_rect_screen = rect;
            }
        }
        Ok(())
    }

    /// Screen-space caret rectangle scaled by the active zoom and DPR.
    pub fn caret_screen_rect(&self) -> Result<Option<GeometryRect>, String> {
        let Some(caret) = &self.active_caret else {
            return Ok(None);
        };
        let rect = GeometryRect {
            x: caret.x,
            y: caret.y,
            width: 1.5,
            height: caret.height,
        };
        self.transform.page_rect_to_screen(rect).map(Some)
    }

    /// Handle pointer down: select topmost object (starting drag preview) or snap caret.
    /// Emits zero worker commands.
    pub fn pointer_down(
        &mut self,
        screen_x: f64,
        screen_y: f64,
        page: u32,
        tolerance: f64,
    ) -> Result<(), String> {
        let pt = self.transform.screen_to_page(screen_x, screen_y)?;
        let revision = self
            .geometry
            .current_binding()
            .map(|b| b.revision)
            .unwrap_or(0);
        if let Some(obj) = self.geometry.hit_test_object(pt.x, pt.y, Some(page), tolerance) {
            let base = as_affine_matrix(&obj.transform).unwrap_or(IDENTITY_MATRIX);
            self.selected_object_id = Some(obj.id.clone());
            self.active_caret = None;
            self.selection = None;
            if !obj.read_only {
                self.drag_preview = Some(DragPreviewState {
                    object_id: obj.id.clone(),
                    page,
                    revision,
                    start_x: pt.x,
                    start_y: pt.y,
                    dx: 0.0,
                    dy: 0.0,
                    base_transform: base,
                    preview_transform: base,
                });
                self.move_events_during_drag = 0;
                self.commands_emitted_during_drag = 0;
            }
            return Ok(());
        }
        self.selected_object_id = None;
        self.drag_preview = None;
        if let Some(hit) = self.geometry.hit_test_text_caret(pt.x, pt.y, Some(page)) {
            self.selection = Some(SelectionRange {
                anchor: hit.clone(),
                focus: hit.clone(),
            });
            self.active_caret = Some(hit);
        }
        Ok(())
    }

    /// Handle pointer move purely locally. NEVER emits a worker command.
    pub fn pointer_move(&mut self, screen_x: f64, screen_y: f64) -> Result<Option<DragPreviewState>, String> {
        let pt = self.transform.screen_to_page(screen_x, screen_y)?;
        if let Some(ref mut preview) = self.drag_preview {
            let dx = pt.x - preview.start_x;
            let dy = pt.y - preview.start_y;
            let [a, b, c, d, e, f] = preview.base_transform;
            preview.dx = dx;
            preview.dy = dy;
            preview.preview_transform = [a, b, c, d, e + dx, f + dy];
            self.move_events_during_drag += 1;
            return Ok(Some(preview.clone()));
        }
        Ok(None)
    }

    /// Finish a drag gesture and emit AT MOST ONE `CommitObjectDrag` command.
    pub fn pointer_up(&mut self) -> Option<ViewportCommand> {
        let preview = self.drag_preview.take()?;
        if preview.dx.abs() <= f64::EPSILON && preview.dy.abs() <= f64::EPSILON {
            return None;
        }
        self.commands_emitted_during_drag += 1;
        Some(ViewportCommand::CommitObjectDrag {
            revision: preview.revision,
            page: preview.page,
            object_id: preview.object_id,
            dx: preview.dx,
            dy: preview.dy,
            final_transform: preview.preview_transform,
        })
    }

    pub fn cancel_drag(&mut self) {
        self.drag_preview = None;
    }

    pub fn drag_stats(&self) -> (u64, u64) {
        (self.move_events_during_drag, self.commands_emitted_during_drag)
    }

    /// Start or update IME preedit composition without mutating the document core.
    pub fn ime_update(
        &mut self,
        preedit: impl Into<String>,
        cursor_utf16: usize,
        replace_range: Option<(i64, i64)>,
    ) -> Result<ImeCompositionState, String> {
        let preedit = preedit.into();
        let clamped = cursor_utf16.min(preedit.encode_utf16().count());
        let candidate_rect_screen = self.compute_candidate_rect_screen(&preedit)?;
        let state = ImeCompositionState {
            preedit,
            cursor_utf16: clamped,
            replace_range,
            candidate_rect_screen,
        };
        self.ime = Some(state.clone());
        Ok(state)
    }

    /// Cancel active IME composition, clearing preedit and emitting zero commands.
    pub fn ime_cancel(&mut self) -> bool {
        self.ime.take().is_some()
    }

    /// Commit IME text, clearing preedit and emitting a single `CommitText` command.
    pub fn ime_commit(&mut self, committed_text: impl Into<String>) -> Option<ViewportCommand> {
        let active_ime = self.ime.take();
        let caret = self.active_caret.as_ref()?;
        let binding = self.geometry.current_binding()?;
        let text = committed_text.into();
        if text.is_empty() {
            return None;
        }
        Some(ViewportCommand::CommitText {
            revision: binding.revision,
            page: binding.page,
            paragraph: caret.paragraph,
            offset: caret.offset,
            replace_range: active_ime.and_then(|s| s.replace_range),
            text,
        })
    }

    fn compute_candidate_rect_screen(&self, preedit: &str) -> Result<GeometryRect, String> {
        let caret_rect = self.caret_screen_rect()?.unwrap_or(GeometryRect {
            x: self.transform.origin_x,
            y: self.transform.origin_y,
            width: 1.5,
            height: 14.0 * self.transform.zoom * self.transform.dpr,
        });
        let char_count = preedit.chars().count().max(1) as f64;
        let s = self.transform.scale()?;
        Ok(GeometryRect {
            x: caret_rect.x,
            y: caret_rect.y + caret_rect.height + 2.0 * s,
            width: (char_count * 10.0 * s).max(16.0 * s),
            height: 22.0 * s,
        })
    }
}


#[cfg(test)]
mod tests {
    use super::*;

    fn sample_geometry() -> (PageGeometryBinding, PageGeometryIndex) {
        let angle = std::f64::consts::FRAC_PI_2;
        let (sin_a, cos_a) = angle.sin_cos();
        // Rotate 90 deg around origin then translate to (200, 100):
        // local rect (0,0)-(100,40) maps to page x:[160,200], y:[100,200].
        let binding = PageGeometryBinding {
            document_id: "doc-p45".into(),
            revision: 4,
            layout_id: 2,
            page: 1,
        };
        let index = PageGeometryIndex {
            revision: 4,
            layout_id: 2,
            page: 1,
            width: 612.0,
            height: 792.0,
            objects: vec![
                GeometryObject {
                    id: "back".into(),
                    kind: "rect".into(),
                    x: 0.0,
                    y: 0.0,
                    width: 100.0,
                    height: 40.0,
                    transform: vec![cos_a, sin_a, -sin_a, cos_a, 200.0, 100.0],
                    z_index: 1,
                    read_only: false,
                },
                GeometryObject {
                    id: "top-rotated".into(),
                    kind: "shape".into(),
                    x: 0.0,
                    y: 0.0,
                    width: 100.0,
                    height: 40.0,
                    transform: vec![cos_a, sin_a, -sin_a, cos_a, 200.0, 100.0],
                    z_index: 5,
                    read_only: false,
                },
            ],
            lines: vec![GeometryLine {
                paragraph: 0,
                line_index: 0,
                x: 50.0,
                y: 80.0,
                width: 60.0,
                height: 16.0,
                vertical: None,
                base_level: 0,
                cell_clip: None,
                read_only_reason: String::new(),
                carets: vec![
                    GeometryCaret {
                        offset: 0,
                        x: 50.0,
                        y: 80.0,
                        height: 16.0,
                        affinity: "after".into(),
                        bidi_level: Some(0),
                        frame_start: None,
                    },
                    GeometryCaret {
                        offset: 1,
                        x: 70.0,
                        y: 80.0,
                        height: 16.0,
                        affinity: "before".into(),
                        bidi_level: Some(0),
                        frame_start: None,
                    },
                    GeometryCaret {
                        offset: 1,
                        x: 70.0,
                        y: 80.0,
                        height: 16.0,
                        affinity: "after".into(),
                        bidi_level: Some(1),
                        frame_start: None,
                    },
                    GeometryCaret {
                        offset: 2,
                        x: 90.0,
                        y: 80.0,
                        height: 16.0,
                        affinity: "before".into(),
                        bidi_level: Some(1),
                        frame_start: None,
                    },
                ],
            }],
            tables: vec![GeometryTable {
                id: "tbl-1".into(),
                x: 40.0,
                y: 300.0,
                width: 200.0,
                height: 80.0,
                row_bounds: vec![0.0, 40.0, 80.0],
                col_bounds: vec![0.0, 100.0, 200.0],
                merged_cells: vec![GeometryMergedCell {
                    row: 0,
                    col: 0,
                    row_span: 1,
                    col_span: 2,
                    bounds: GeometryRect {
                        x: 0.0,
                        y: 0.0,
                        width: 200.0,
                        height: 40.0,
                    },
                }],
            }],
        };
        (binding, index)
    }

    #[test]
    fn single_commit_drag_emits_zero_commands_on_moves_and_one_on_release() {
        let (binding, index) = sample_geometry();
        let mut vp = ViewportState::new(ViewportTransform {
            zoom: 2.0,
            dpr: 1.0,
            ..ViewportTransform::default()
        });
        vp.geometry = PageGeometryCache::new(
            ObjectTransformSpace::ObjectLocal,
            TableBoundsSpace::TableLocal,
        );
        vp.geometry.set(&binding, index).expect("set geometry");

        // Page (180, 150) is inside the rotated object -> screen (360, 300) at 2x zoom.
        vp.pointer_down(360.0, 300.0, 1, 0.0).expect("pointer down");
        assert_eq!(vp.selected_object_id.as_deref(), Some("top-rotated"));

        for step in 1..=50 {
            let preview = vp
                .pointer_move(360.0 + step as f64 * 2.0, 300.0 + step as f64 * 4.0)
                .expect("pointer move")
                .expect("active drag preview");
            assert!((preview.dx - step as f64).abs() < 1e-9);
            assert!((preview.dy - step as f64 * 2.0).abs() < 1e-9);
        }
        assert_eq!(vp.drag_stats(), (50, 0));

        let cmd = vp.pointer_up().expect("single commit command");
        assert_eq!(vp.drag_stats(), (50, 1));
        match cmd {
            ViewportCommand::CommitObjectDrag {
                revision,
                page,
                object_id,
                dx,
                dy,
                ..
            } => {
                assert_eq!(revision, 4);
                assert_eq!(page, 1);
                assert_eq!(object_id, "top-rotated");
                assert!((dx - 50.0).abs() < 1e-9);
                assert!((dy - 100.0).abs() < 1e-9);
            }
            other => panic!("unexpected command: {other:?}"),
        }
        assert!(vp.pointer_up().is_none());
    }

    #[test]
    fn ime_composition_tracks_candidate_rect_cancel_and_commit() {
        let (binding, index) = sample_geometry();
        let mut vp = ViewportState::new(ViewportTransform {
            zoom: 1.5,
            dpr: 2.0,
            ..ViewportTransform::default()
        });
        vp.geometry = PageGeometryCache::new(
            ObjectTransformSpace::ObjectLocal,
            TableBoundsSpace::TableLocal,
        );
        vp.geometry.set(&binding, index).expect("set geometry");

        // Click near right half of grapheme [50, 70] -> snaps to offset 1 (x=70).
        // Screen scale = 1.5 * 2.0 = 3.0 -> click page x=62 => screen x=186, page y=88 => screen y=264.
        vp.pointer_down(186.0, 264.0, 1, 0.0).expect("caret click");
        assert_eq!(vp.active_caret.as_ref().map(|c| c.offset), Some(1));

        let composing = vp.ime_update("中文", 1, Some((1, 1))).expect("ime update");
        assert_eq!(composing.preedit, "中文");
        assert!((composing.candidate_rect_screen.x - 210.0).abs() < 1e-6);
        assert!(composing.candidate_rect_screen.y > 240.0 + 48.0);

        assert!(vp.ime_cancel());
        assert!(vp.ime.is_none());
        assert!(!vp.ime_cancel());

        vp.ime_update("nihao", 5, Some((1, 1))).expect("ime restart");
        let committed = vp.ime_commit("你好").expect("ime commit");
        assert!(vp.ime.is_none());
        match committed {
            ViewportCommand::CommitText {
                revision,
                page,
                paragraph,
                offset,
                replace_range,
                text,
            } => {
                assert_eq!(revision, 4);
                assert_eq!(page, 1);
                assert_eq!(paragraph, 0);
                assert_eq!(offset, 1);
                assert_eq!(replace_range, Some((1, 1)));
                assert_eq!(text, "你好");
            }
            other => panic!("unexpected command: {other:?}"),
        }
    }

    #[test]
    fn zoom_caret_scaling_and_merged_table_lookup_remain_accurate() {
        let (binding, index) = sample_geometry();
        let mut vp = ViewportState::new(ViewportTransform::default());
        vp.geometry = PageGeometryCache::new(
            ObjectTransformSpace::ObjectLocal,
            TableBoundsSpace::TableLocal,
        );
        vp.geometry.set(&binding, index).expect("set geometry");
        vp.pointer_down(70.0, 88.0, 1, 0.0).expect("caret down");

        for (zoom, dpr) in [(0.5, 1.0), (1.0, 1.0), (1.5, 2.0), (2.0, 2.0), (3.0, 1.0)] {
            vp.transform.dpr = dpr;
            vp.set_zoom(zoom).expect("set zoom");
            let caret = vp.caret_screen_rect().expect("rect").expect("some");
            let expected_x = 70.0 * zoom * dpr;
            let expected_y = 80.0 * zoom * dpr;
            assert!((caret.x - expected_x).abs() < 1e-6);
            assert!((caret.y - expected_y).abs() < 1e-6);
            let roundtrip = vp.transform.screen_to_page(caret.x, caret.y).expect("roundtrip");
            assert!((roundtrip.x - 70.0).abs() < 1e-6);
            assert!((roundtrip.y - 80.0).abs() < 1e-6);
        }

        let merged = vp
            .geometry
            .hit_test_table_cell(180.0, 320.0, Some(1))
            .expect("merged cell hit");
        assert!(merged.merged);
        assert_eq!((merged.row, merged.col, merged.row_span, merged.col_span), (0, 0, 1, 2));
    }

    #[test]
    fn cancel_drag_and_vertical_bidi_hit_test_preserve_semantics() {
        let binding = PageGeometryBinding {
            document_id: "doc-vert".into(),
            revision: 2,
            layout_id: 1,
            page: 1,
        };
        let index = PageGeometryIndex {
            revision: 2,
            layout_id: 1,
            page: 1,
            width: 612.0,
            height: 792.0,
            objects: vec![GeometryObject {
                id: "movable".into(),
                kind: "rect".into(),
                x: 10.0,
                y: 10.0,
                width: 80.0,
                height: 60.0,
                transform: vec![1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
                z_index: 1,
                read_only: false,
            }],
            lines: vec![
                // Vertical line rotated 90 degrees with two caret stops.
                GeometryLine {
                    paragraph: 1,
                    line_index: 0,
                    x: 300.0,
                    y: 50.0,
                    width: 18.0,
                    height: 60.0,
                    vertical: Some([0.0, 1.0, -1.0, 0.0, 0.0, 0.0]),
                    base_level: 0,
                    cell_clip: None,
                    read_only_reason: String::new(),
                    carets: vec![
                        GeometryCaret {
                            offset: 0,
                            x: 300.0,
                            y: 50.0,
                            height: 18.0,
                            affinity: "after".into(),
                            bidi_level: Some(0),
                            frame_start: None,
                        },
                        GeometryCaret {
                            offset: 1,
                            x: 300.0,
                            y: 90.0,
                            height: 18.0,
                            affinity: "before".into(),
                            bidi_level: Some(0),
                            frame_start: None,
                        },
                    ],
                },
                // RTL grapheme spanning x=[100, 140], higher offset on the left.
                GeometryLine {
                    paragraph: 2,
                    line_index: 0,
                    x: 100.0,
                    y: 200.0,
                    width: 40.0,
                    height: 16.0,
                    vertical: None,
                    base_level: 1,
                    cell_clip: None,
                    read_only_reason: String::new(),
                    carets: vec![
                        GeometryCaret {
                            offset: 4,
                            x: 140.0,
                            y: 200.0,
                            height: 16.0,
                            affinity: "after".into(),
                            bidi_level: Some(1),
                            frame_start: None,
                        },
                        GeometryCaret {
                            offset: 5,
                            x: 100.0,
                            y: 200.0,
                            height: 16.0,
                            affinity: "before".into(),
                            bidi_level: Some(1),
                            frame_start: None,
                        },
                    ],
                },
            ],
            tables: Vec::new(),
        };

        let mut vp = ViewportState::new(ViewportTransform::default());
        vp.geometry.set(&binding, index).expect("set geometry");

        vp.pointer_down(30.0, 30.0, 1, 0.0).expect("down");
        let _ = vp.pointer_move(60.0, 70.0).expect("move");
        vp.cancel_drag();
        assert!(vp.pointer_up().is_none());
        assert_eq!(vp.drag_stats(), (1, 0));

        let vhit = vp
            .geometry
            .hit_test_text_caret(292.0, 92.0, Some(1))
            .expect("vertical hit");
        assert_eq!(vhit.paragraph, 1);
        assert_eq!(vhit.offset, 1);

        // Clicking right of midpoint (125 > 120) snaps to offset 4 (right edge x=140).
        let rtl_hit = vp
            .geometry
            .hit_test_text_caret(125.0, 208.0, Some(1))
            .expect("rtl hit");
        assert_eq!(rtl_hit.paragraph, 2);
        assert_eq!(rtl_hit.offset, 4);
        assert_eq!(rtl_hit.bidi_level, 1);
    }
}
