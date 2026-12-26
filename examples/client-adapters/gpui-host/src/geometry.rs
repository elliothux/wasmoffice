//! Pure-`std` P31 `PageGeometryIndex` types, coordinate transforms,
//! inverse-transformed object hit testing, BiDi/vertical caret snapping,
//! and merged table cell lookup.

use std::collections::BTreeMap;

pub type AffineMatrix = [f64; 6];

const CLIP_EPSILON: f64 = 0.01;
const DET_EPSILON: f64 = 1e-12;

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct GeometryPoint {
    pub x: f64,
    pub y: f64,
}

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct GeometryRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl GeometryRect {
    pub fn contains(&self, x: f64, y: f64, tolerance: f64) -> bool {
        x >= self.x - tolerance
            && x <= self.x + self.width + tolerance
            && y >= self.y - tolerance
            && y <= self.y + self.height + tolerance
    }
}

#[derive(Copy, Clone, Debug, PartialEq)]
pub struct ViewportTransform {
    pub zoom: f64,
    pub dpr: f64,
    pub scroll_x: f64,
    pub scroll_y: f64,
    pub origin_x: f64,
    pub origin_y: f64,
    pub page_x: f64,
    pub page_y: f64,
}

impl Default for ViewportTransform {
    fn default() -> Self {
        Self {
            zoom: 1.0,
            dpr: 1.0,
            scroll_x: 0.0,
            scroll_y: 0.0,
            origin_x: 0.0,
            origin_y: 0.0,
            page_x: 0.0,
            page_y: 0.0,
        }
    }
}

impl ViewportTransform {
    pub fn scale(&self) -> Result<f64, String> {
        let s = self.zoom * self.dpr;
        if !s.is_finite() || s <= 0.0 {
            return Err(format!("invalid viewport scale: {s}"));
        }
        Ok(s)
    }

    pub fn screen_to_page(&self, x: f64, y: f64) -> Result<GeometryPoint, String> {
        let s = self.scale()?;
        Ok(GeometryPoint {
            x: (x - self.origin_x + self.scroll_x) / s - self.page_x,
            y: (y - self.origin_y + self.scroll_y) / s - self.page_y,
        })
    }

    pub fn page_to_screen(&self, x: f64, y: f64) -> Result<GeometryPoint, String> {
        let s = self.scale()?;
        Ok(GeometryPoint {
            x: self.origin_x - self.scroll_x + (self.page_x + x) * s,
            y: self.origin_y - self.scroll_y + (self.page_y + y) * s,
        })
    }

    pub fn page_rect_to_screen(&self, rect: GeometryRect) -> Result<GeometryRect, String> {
        let s = self.scale()?;
        let tl = self.page_to_screen(rect.x, rect.y)?;
        Ok(GeometryRect {
            x: tl.x,
            y: tl.y,
            width: rect.width * s,
            height: rect.height * s,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PageGeometryBinding {
    pub document_id: String,
    pub revision: i64,
    pub layout_id: i64,
    pub page: u32,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq, Default)]
pub enum ObjectTransformSpace {
    #[default]
    Page,
    ObjectLocal,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq, Default)]
pub enum TableBoundsSpace {
    #[default]
    Page,
    TableLocal,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GeometryObject {
    pub id: String,
    pub kind: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub transform: Vec<f64>,
    pub z_index: i32,
    pub read_only: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GeometryCaret {
    pub offset: i64,
    pub x: f64,
    pub y: f64,
    pub height: f64,
    pub affinity: String,
    pub bidi_level: Option<i32>,
    pub frame_start: Option<i64>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GeometryLine {
    pub paragraph: i32,
    pub line_index: i64,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub vertical: Option<AffineMatrix>,
    pub base_level: i32,
    pub cell_clip: Option<GeometryRect>,
    pub read_only_reason: String,
    pub carets: Vec<GeometryCaret>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GeometryMergedCell {
    pub row: i32,
    pub col: i32,
    pub row_span: i32,
    pub col_span: i32,
    pub bounds: GeometryRect,
}

#[derive(Clone, Debug, PartialEq)]
pub struct GeometryTable {
    pub id: String,
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
    pub row_bounds: Vec<f64>,
    pub col_bounds: Vec<f64>,
    pub merged_cells: Vec<GeometryMergedCell>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PageGeometryIndex {
    pub revision: i64,
    pub layout_id: i64,
    pub page: u32,
    pub width: f64,
    pub height: f64,
    pub objects: Vec<GeometryObject>,
    pub lines: Vec<GeometryLine>,
    pub tables: Vec<GeometryTable>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CaretHit {
    pub paragraph: i32,
    pub line_index: i64,
    pub offset: i64,
    pub affinity: String,
    pub bidi_level: i32,
    pub frame_start: Option<i64>,
    pub x: f64,
    pub y: f64,
    pub height: f64,
    pub read_only_reason: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct TableCellHit {
    pub table_id: String,
    pub row: i32,
    pub col: i32,
    pub row_span: i32,
    pub col_span: i32,
    pub merged: bool,
    pub bounds: GeometryRect,
}

#[derive(Clone, Debug)]
struct CachedPage {
    index: PageGeometryIndex,
    objects_desc: Vec<GeometryObject>,
}

/// Foreground cache mirroring `packages/web-core/src/page-geometry-index.ts`.
#[derive(Clone, Debug, Default)]
pub struct PageGeometryCache {
    object_space: ObjectTransformSpace,
    table_space: TableBoundsSpace,
    document_id: Option<String>,
    revision: Option<i64>,
    layout_id: Option<i64>,
    active_page: Option<u32>,
    pages: BTreeMap<u32, CachedPage>,
}

impl PageGeometryCache {
    pub fn new(object_space: ObjectTransformSpace, table_space: TableBoundsSpace) -> Self {
        Self {
            object_space,
            table_space,
            ..Self::default()
        }
    }

    pub fn set(
        &mut self,
        binding: &PageGeometryBinding,
        index: PageGeometryIndex,
    ) -> Result<(), String> {
        if index.revision != binding.revision
            || index.layout_id != binding.layout_id
            || index.page != binding.page
        {
            return Err(format!(
                "PageGeometryIndex binding mismatch: expected r{}/l{}/p{}, got r{}/l{}/p{}",
                binding.revision,
                binding.layout_id,
                binding.page,
                index.revision,
                index.layout_id,
                index.page
            ));
        }
        let same_doc = self.document_id.as_deref() == Some(binding.document_id.as_str())
            && self.revision == Some(binding.revision)
            && self.layout_id == Some(binding.layout_id);
        if !same_doc {
            self.pages.clear();
            self.document_id = Some(binding.document_id.clone());
            self.revision = Some(binding.revision);
            self.layout_id = Some(binding.layout_id);
        }
        let mut order: Vec<(usize, GeometryObject)> =
            index.objects.iter().cloned().enumerate().collect();
        order.sort_by(|(ord_a, a), (ord_b, b)| {
            b.z_index.cmp(&a.z_index).then_with(|| ord_b.cmp(ord_a))
        });
        let objects_desc = order.into_iter().map(|(_, obj)| obj).collect();
        self.pages.insert(
            binding.page,
            CachedPage {
                index,
                objects_desc,
            },
        );
        self.active_page = Some(binding.page);
        Ok(())
    }

    pub fn current_binding(&self) -> Option<PageGeometryBinding> {
        Some(PageGeometryBinding {
            document_id: self.document_id.clone()?,
            revision: self.revision?,
            layout_id: self.layout_id?,
            page: self.active_page?,
        })
    }

    pub fn get(&self, page: u32) -> Option<&PageGeometryIndex> {
        self.pages.get(&page).map(|entry| &entry.index)
    }

    pub fn clear(&mut self) {
        self.pages.clear();
        self.document_id = None;
        self.revision = None;
        self.layout_id = None;
        self.active_page = None;
    }

    pub fn hit_test_object(
        &self,
        page_x: f64,
        page_y: f64,
        page: Option<u32>,
        tolerance: f64,
    ) -> Option<&GeometryObject> {
        let p = page.or(self.active_page)?;
        let entry = self.pages.get(&p)?;
        entry
            .objects_desc
            .iter()
            .find(|obj| object_contains(obj, page_x, page_y, tolerance, self.object_space))
    }

    pub fn hit_test_text_caret(
        &self,
        page_x: f64,
        page_y: f64,
        page: Option<u32>,
    ) -> Option<CaretHit> {
        let p = page.or(self.active_page)?;
        let entry = self.pages.get(&p)?;
        let mut best: Option<(&GeometryLine, bool, f64, f64, f64)> = None;
        for line in &entry.index.lines {
            if line.carets.is_empty() {
                continue;
            }
            if let Some(clip) = line.cell_clip {
                if !clip.contains(page_x, page_y, CLIP_EPSILON) {
                    continue;
                }
            }
            let (inside, dy, dx, dist) = line_distance(line, page_x, page_y);
            let better = match best {
                None => true,
                Some((_, b_in, b_dy, b_dx, b_dist)) => {
                    (inside && !b_in)
                        || (inside == b_in
                            && if inside {
                                dist < b_dist - 1e-6
                            } else {
                                dy < b_dy - 1e-6
                                    || ((dy - b_dy).abs() <= 1e-6 && dx < b_dx - 1e-6)
                                    || ((dy - b_dy).abs() <= 1e-6
                                        && (dx - b_dx).abs() <= 1e-6
                                        && dist < b_dist - 1e-6)
                            })
                }
            };
            if better {
                best = Some((line, inside, dy, dx, dist));
            }
        }
        let (line, _, _, _, _) = best?;
        let caret = nearest_caret_stop(line, page_x, page_y)?;
        Some(CaretHit {
            paragraph: line.paragraph,
            line_index: line.line_index,
            offset: caret.offset,
            affinity: caret.affinity.clone(),
            bidi_level: caret.bidi_level.unwrap_or(line.base_level),
            frame_start: caret.frame_start,
            x: caret.x,
            y: caret.y,
            height: caret.height,
            read_only_reason: line.read_only_reason.clone(),
        })
    }

    pub fn hit_test_table_cell(
        &self,
        page_x: f64,
        page_y: f64,
        page: Option<u32>,
    ) -> Option<TableCellHit> {
        let p = page.or(self.active_page)?;
        let entry = self.pages.get(&p)?;
        let offset_local = self.table_space == TableBoundsSpace::TableLocal;
        let mut best: Option<(TableCellHit, f64)> = None;
        for table in entry.index.tables.iter().rev() {
            let area = table.width.max(0.0) * table.height.max(0.0);
            if let Some((_, best_area)) = &best {
                if area >= *best_area {
                    continue;
                }
            }
            let rect = GeometryRect {
                x: table.x,
                y: table.y,
                width: table.width,
                height: table.height,
            };
            if !rect.contains(page_x, page_y, CLIP_EPSILON) {
                continue;
            }
            if let Some(hit) = resolve_table_cell(table, page_x, page_y, offset_local) {
                best = Some((hit, area));
            }
        }
        best.map(|(hit, _)| hit)
    }
}

pub(crate) fn as_affine_matrix(values: &[f64]) -> Option<AffineMatrix> {
    if values.len() != 6 || values.iter().any(|v| !v.is_finite()) {
        return None;
    }
    Some([values[0], values[1], values[2], values[3], values[4], values[5]])
}

fn apply_inverse_matrix(m: AffineMatrix, x: f64, y: f64) -> Option<GeometryPoint> {
    let det = m[0] * m[3] - m[1] * m[2];
    if det.abs() <= DET_EPSILON {
        return None;
    }
    let tx = x - m[4];
    let ty = y - m[5];
    Some(GeometryPoint {
        x: (m[3] * tx - m[2] * ty) / det,
        y: (-m[1] * tx + m[0] * ty) / det,
    })
}

fn distance_to_interval(value: f64, start: f64, end: f64) -> f64 {
    let lo = start.min(end);
    let hi = start.max(end);
    if value < lo {
        lo - value
    } else if value > hi {
        value - hi
    } else {
        0.0
    }
}

fn distance_to_segment(px: f64, py: f64, ax: f64, ay: f64, bx: f64, by: f64) -> f64 {
    let dx = bx - ax;
    let dy = by - ay;
    let len_sq = dx * dx + dy * dy;
    if len_sq <= DET_EPSILON {
        return (px - ax).hypot(py - ay);
    }
    let t = (((px - ax) * dx + (py - ay) * dy) / len_sq).clamp(0.0, 1.0);
    (px - (ax + t * dx)).hypot(py - (ay + t * dy))
}

fn find_bound_index(bounds: &[f64], value: f64, offset: f64) -> Option<usize> {
    if bounds.len() < 2 {
        return None;
    }
    let last = bounds.len() - 1;
    for i in 0..last {
        let s = bounds[i] + offset;
        let e = bounds[i + 1] + offset;
        let lo = s.min(e);
        let hi = s.max(e);
        let edge_eps = if i == last - 1 { CLIP_EPSILON } else { 0.0 };
        if value >= lo - CLIP_EPSILON && value <= hi + edge_eps {
            return Some(i);
        }
    }
    None
}

fn object_contains(
    object: &GeometryObject,
    page_x: f64,
    page_y: f64,
    tolerance: f64,
    space: ObjectTransformSpace,
) -> bool {
    let (mut lx, mut ly) = (page_x, page_y);
    if let Some(matrix) = as_affine_matrix(&object.transform) {
        let Some(inv) = apply_inverse_matrix(matrix, page_x, page_y) else {
            return false;
        };
        lx = inv.x;
        ly = inv.y;
    } else if object.transform.len() == 6 {
        return false;
    }
    let bounds = match space {
        ObjectTransformSpace::ObjectLocal => GeometryRect {
            x: 0.0,
            y: 0.0,
            width: object.width,
            height: object.height,
        },
        ObjectTransformSpace::Page => GeometryRect {
            x: object.x,
            y: object.y,
            width: object.width,
            height: object.height,
        },
    };
    bounds.contains(lx, ly, tolerance)
}

fn line_distance(line: &GeometryLine, page_x: f64, page_y: f64) -> (bool, f64, f64, f64) {
    if let Some(vertical) = line.vertical {
        let mut min_seg = f64::INFINITY;
        for c in &line.carets {
            let ex = c.x + c.height * vertical[2];
            let ey = c.y + c.height * vertical[3];
            min_seg = min_seg.min(distance_to_segment(page_x, page_y, c.x, c.y, ex, ey));
        }
        let inside = min_seg <= (line.height * 0.5).max(2.0);
        return (inside, min_seg, 0.0, min_seg);
    }
    let (left, right, top, bottom) = match line.cell_clip {
        Some(clip) => (
            line.x.max(clip.x),
            (line.x + line.width).min(clip.x + clip.width),
            line.y.max(clip.y),
            (line.y + line.height).min(clip.y + clip.height),
        ),
        None => (line.x, line.x + line.width, line.y, line.y + line.height),
    };
    let dx = distance_to_interval(page_x, left, right);
    let dy = distance_to_interval(page_y, top, bottom);
    let inside = dx <= CLIP_EPSILON && dy <= CLIP_EPSILON;
    let center_dist = (page_x - (left + right) / 2.0).hypot(page_y - (top + bottom) / 2.0);
    (inside, dy, dx, if inside { center_dist } else { dx.hypot(dy) })
}

fn nearest_caret_stop<'a>(
    line: &'a GeometryLine,
    page_x: f64,
    page_y: f64,
) -> Option<&'a GeometryCaret> {
    let regular: Vec<&GeometryCaret> = line
        .carets
        .iter()
        .filter(|c| c.frame_start.is_none())
        .collect();
    let candidates: Vec<&GeometryCaret> = if regular.is_empty() {
        line.carets.iter().collect()
    } else {
        regular
    };
    let mut best: Option<(&GeometryCaret, f64, f64)> = None;
    for &caret in &candidates {
        let dist = match line.vertical {
            Some(v) => distance_to_segment(
                page_x,
                page_y,
                caret.x,
                caret.y,
                caret.x + caret.height * v[2],
                caret.y + caret.height * v[3],
            ),
            None => (page_x - caret.x).abs(),
        };
        let secondary = match line.vertical {
            Some(_) => (page_x - caret.x).hypot(page_y - caret.y),
            None => distance_to_interval(page_y, caret.y, caret.y + caret.height),
        };
        let better = match best {
            None => true,
            Some((b, b_dist, b_sec)) => {
                dist < b_dist - 1e-6
                    || ((dist - b_dist).abs() <= 1e-6
                        && (secondary < b_sec - 1e-6
                            || ((secondary - b_sec).abs() <= 1e-6
                                && caret.affinity == "after"
                                && b.affinity == "before")))
            }
        };
        if better {
            best = Some((caret, dist, secondary));
        }
    }
    let best_caret = best.map(|(c, _, _)| c)?;
    if line.vertical.is_none() {
        let mut graphemes: Vec<(&GeometryCaret, &GeometryCaret)> = Vec::new();
        for pair in candidates.windows(2) {
            let (a, b) = (pair[0], pair[1]);
            if a.affinity == "after" && b.affinity == "before" && b.offset > a.offset {
                let (left, right) = if a.x <= b.x { (a, b) } else { (b, a) };
                graphemes.push((left, right));
            }
        }
        for &(left, right) in &graphemes {
            if page_x <= left.x || page_x > right.x {
                continue;
            }
            if left.offset > right.offset && (page_x - right.x).abs() <= 1e-6 {
                if let Some(&(next_left, _)) = graphemes
                    .iter()
                    .find(|(nl, nr)| (nl.x - page_x).abs() <= 1e-6 && nl.offset < nr.offset)
                {
                    return Some(next_left);
                }
            }
            let snapped = if page_x > (left.x + right.x) / 2.0 {
                right
            } else {
                left
            };
            return if snapped.offset == best_caret.offset && (snapped.x - best_caret.x).abs() <= 1e-6 {
                Some(best_caret)
            } else {
                Some(snapped)
            };
        }
    }
    Some(best_caret)
}

fn resolve_table_cell(
    table: &GeometryTable,
    page_x: f64,
    page_y: f64,
    offset_local: bool,
) -> Option<TableCellHit> {
    let ox = if offset_local { table.x } else { 0.0 };
    let oy = if offset_local { table.y } else { 0.0 };
    if table.row_bounds.len() < 2 || table.col_bounds.len() < 2 {
        for m in &table.merged_cells {
            let bounds = GeometryRect {
                x: m.bounds.x + ox,
                y: m.bounds.y + oy,
                width: m.bounds.width,
                height: m.bounds.height,
            };
            if bounds.contains(page_x, page_y, CLIP_EPSILON) {
                return Some(TableCellHit {
                    table_id: table.id.clone(),
                    row: m.row,
                    col: m.col,
                    row_span: m.row_span,
                    col_span: m.col_span,
                    merged: true,
                    bounds,
                });
            }
        }
        return None;
    }
    let row = find_bound_index(&table.row_bounds, page_y, oy)? as i32;
    let col = find_bound_index(&table.col_bounds, page_x, ox)? as i32;
    for m in &table.merged_cells {
        if row >= m.row && row < m.row + m.row_span && col >= m.col && col < m.col + m.col_span {
            return Some(TableCellHit {
                table_id: table.id.clone(),
                row: m.row,
                col: m.col,
                row_span: m.row_span,
                col_span: m.col_span,
                merged: true,
                bounds: GeometryRect {
                    x: m.bounds.x + ox,
                    y: m.bounds.y + oy,
                    width: m.bounds.width,
                    height: m.bounds.height,
                },
            });
        }
    }
    let x0 = table.col_bounds[col as usize] + ox;
    let x1 = table.col_bounds[col as usize + 1] + ox;
    let y0 = table.row_bounds[row as usize] + oy;
    let y1 = table.row_bounds[row as usize + 1] + oy;
    Some(TableCellHit {
        table_id: table.id.clone(),
        row,
        col,
        row_span: 1,
        col_span: 1,
        merged: false,
        bounds: GeometryRect {
            x: x0.min(x1),
            y: y0.min(y1),
            width: (x1 - x0).abs(),
            height: (y1 - y0).abs(),
        },
    })
}
