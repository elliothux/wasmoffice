//! Raster hint helpers matching `packages/web-core/src/drawing-{glyphs,path,layer}.ts`,
//! `pdf-pixels.ts`, and `image-clip.ts`.

use tiny_skia::{Path, PathBuilder};

use crate::cursor::{DrawStyle, PathSegment, RasterMode, RectangleDashSpan, SceneMatrix, SceneRect};

/// Exact equivalent of JavaScript `Math.round` (round half toward +infinity) for finite floats.
#[inline]
pub(crate) fn js_round(v: f64) -> f64 {
    let f = v.floor();
    if v - f >= 0.5 { f + 1.0 } else { f }
}

#[inline]
fn aligned(m: SceneMatrix) -> bool {
    (m.b == 0.0 && m.c == 0.0) || (m.a == 0.0 && m.d == 0.0)
}

#[inline]
pub(crate) fn pixel_edges(min: f64, max: f64, pdf: bool) -> (f64, f64) {
    let mut first = js_round(min);
    let mut last = js_round(max);
    if first == last {
        if !pdf && min + max < first * 2.0 {
            first -= 1.0;
        } else {
            last += 1.0;
        }
    }
    (first, last)
}

fn push_rect(pb: &mut PathBuilder, x: f64, y: f64, w: f64, h: f64) {
    pb.move_to(x as f32, y as f32);
    pb.line_to((x + w) as f32, y as f32);
    pb.line_to((x + w) as f32, (y + h) as f32);
    pb.line_to(x as f32, (y + h) as f32);
    pb.close();
}

fn floor_image_edge(value: f64) -> f64 {
    let integer = js_round(value);
    if (value - integer).abs() <= 2.0 * f64::EPSILON * value.abs() {
        integer
    } else {
        value.floor()
    }
}

/// Matches `packages/web-core/src/drawing-path.ts` (`alignImageFrame`).
pub(crate) fn align_image_frame_matrix(m: SceneMatrix, rect: SceneRect) -> Option<SceneMatrix> {
    if rect.width <= 0.0 || rect.height <= 0.0 || m.b != 0.0 || m.c != 0.0 || m.a <= 0.0 || m.d <= 0.0 {
        return None;
    }
    let left = floor_image_edge(m.a * rect.x + m.e);
    let top = floor_image_edge(m.d * rect.y + m.f);
    let right = floor_image_edge(m.a * (rect.x + rect.width) + m.e) + 1.0;
    let bottom = floor_image_edge(m.d * (rect.y + rect.height) + m.f) + 1.0;
    if !left.is_finite() || !top.is_finite() || !right.is_finite() || !bottom.is_finite() {
        return None;
    }
    let a = (right - left) / rect.width;
    let d = (bottom - top) / rect.height;
    Some(SceneMatrix {
        a,
        b: 0.0,
        c: 0.0,
        d,
        e: left - a * rect.x,
        f: top - d * rect.y,
    })
}

/// Matches `packages/web-core/src/drawing-layer.ts` (`drawingBackingClip`).
pub(crate) fn drawing_backing_clip(
    canvas_w: u32,
    canvas_h: u32,
    region_w: f64,
    region_h: f64,
    backing_clip: bool,
    m: SceneMatrix,
) -> Option<SceneRect> {
    if backing_clip
        && m.b == 0.0
        && m.c == 0.0
        && m.e == 0.0
        && m.f == 0.0
        && m.a > 0.0
        && m.d > 0.0
        && canvas_w == (region_w * m.a).ceil() as u32
        && canvas_h == (region_h * m.d).ceil() as u32
    {
        Some(SceneRect {
            x: 0.0,
            y: 0.0,
            width: canvas_w as f64 / m.a,
            height: canvas_h as f64 / m.d,
        })
    } else {
        None
    }
}

/// Snap glyph transform matching `packages/web-core/src/drawing-glyphs.ts` lines 327-386.
/// Returns `None` when `pixel_size` rounds the em height to `0`.
pub(crate) fn snap_glyph_transform(
    matrix: SceneMatrix,
    mode: RasterMode,
    pixel_size: bool,
    upem: i32,
    bounds: Option<[i32; 4]>,
    stroke_width: f64,
) -> Option<SceneMatrix> {
    let mut m = matrix;
    if pixel_size && m.b == 0.0 && m.c == 0.0 && upem > 0 {
        let height = js_round(m.d.abs() * upem as f64);
        if height == 0.0 {
            return None;
        }
        let scale = height / upem as f64;
        m.d = m.d.signum() * scale;
    }
    let quarter_turn = m.a == 0.0 && m.d == 0.0;
    let raster_mode = if quarter_turn && mode == RasterMode::Fractional {
        RasterMode::Coverage
    } else {
        mode
    };
    let axis_aligned = (m.b == 0.0 && m.c == 0.0) || (raster_mode == RasterMode::Coverage && quarter_turn);
    if (stroke_width == 0.0 || pixel_size) && axis_aligned {
        let axis = if quarter_turn { 0usize } else { 1usize };
        let scale = if quarter_turn { m.b } else { m.d };
        let cache_height = bounds.map_or(0, |b| {
            ((scale * b[axis + 2] as f64).trunc() - (scale * b[axis] as f64).trunc()).abs() as i64 + 3
        });
        let phases = if !pixel_size && cache_height > 50 { 1.0 } else { 4.0 };
        let phased_turn = raster_mode == RasterMode::Coverage && quarter_turn && bounds.is_some() && !pixel_size;
        m.e = if raster_mode == RasterMode::Fractional
            || phased_turn
            || (raster_mode == RasterMode::Coverage && m.b == 0.0 && m.c == 0.0 && !pixel_size)
        {
            (m.e * phases + if pixel_size { 0.5 } else { 0.0 }).floor() / phases
        } else if raster_mode == RasterMode::Coverage {
            m.e
        } else {
            m.e.trunc()
        };
        m.f = if pixel_size {
            (m.f + 0.5).floor()
        } else if raster_mode == RasterMode::Integer {
            m.f.trunc()
        } else {
            m.f.floor()
        };
    }
    Some(m)
}

/// Device-space hollow rectangle stroke path matching `pdf-pixels.ts` `pixelEdges`.
#[allow(clippy::too_many_arguments)]
pub(crate) fn snapped_rect_stroke_path(
    m: SceneMatrix,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    line_width: f64,
    style: &DrawStyle,
    pdf: bool,
) -> Option<Path> {
    if !(line_width > 0.0) || !style.dash.is_empty() || style.join != 0 || style.miter < std::f64::consts::SQRT_2 {
        return None;
    }
    let scale = m.a.abs().max(m.b.abs()).max(m.c.abs()).max(m.d.abs());
    let eps = scale * f64::EPSILON * 16.0;
    let diagonal = m.b.abs() <= eps && m.c.abs() <= eps;
    let quarter = m.a.abs() <= eps && m.d.abs() <= eps;
    let det = m.a * m.d - m.b * m.c;
    if (!diagonal && !quarter) || det == 0.0 || !det.is_finite() || !aligned(m) || w == 0.0 || h == 0.0 {
        return None;
    }
    let (x0, y0) = m.transform_point(x, y);
    let (x1, y1) = m.transform_point(x + w, y + h);
    let min_x = x0.min(x1);
    let max_x = x0.max(x1);
    let min_y = y0.min(y1);
    let max_y = y0.max(y1);
    if !min_x.is_finite() || !min_y.is_finite() || !max_x.is_finite() || !max_y.is_finite() {
        return None;
    }
    let wx = line_width * (if diagonal { m.a.abs() } else { m.c.abs() }) / 2.0;
    let wy = line_width * (if diagonal { m.d.abs() } else { m.b.abs() }) / 2.0;
    let (left, inner_left) = pixel_edges(min_x - wx, min_x + wx, pdf);
    let (inner_right, right) = pixel_edges(max_x - wx, max_x + wx, pdf);
    let (top, inner_top) = pixel_edges(min_y - wy, min_y + wy, pdf);
    let (inner_bottom, bottom) = pixel_edges(max_y - wy, max_y + wy, pdf);
    let raw_inner_x = max_x - min_x - wx * 2.0;
    let raw_inner_y = max_y - min_y - wy * 2.0;
    if (raw_inner_x > 0.0 && wx * 2.0 < 0.25 && inner_right <= inner_left)
        || (raw_inner_y > 0.0 && wy * 2.0 < 0.25 && inner_bottom <= inner_top)
    {
        return None;
    }
    let mut pb = PathBuilder::new();
    push_rect(&mut pb, left, top, right - left, bottom - top);
    if inner_right > inner_left && inner_bottom > inner_top {
        push_rect(
            &mut pb,
            inner_left,
            inner_top,
            inner_right - inner_left,
            inner_bottom - inner_top,
        );
    }
    pb.finish()
}

pub(crate) fn snapped_path_rectangles(
    m: SceneMatrix,
    path: &[PathSegment],
    line_width: f64,
    style: &DrawStyle,
    stroke_geometry: &str,
    pdf_base: bool,
    prepared_dashes: Option<&[RectangleDashSpan]>,
) -> Option<(Path, Option<Path>)> {
    let open = stroke_geometry == "openRectangle";
    if !open && stroke_geometry != "rectangles" {
        return None;
    }
    if open && (style.cap != 0 || style.join != 0) {
        return None;
    }
    let pdf = pdf_base || open;
    let length = path.len();
    if !(line_width > 0.0)
        || length == 0
        || length % 5 != 0
        || style.join != 0
        || style.miter < std::f64::consts::SQRT_2
    {
        return None;
    }
    let dashed = !style.dash.is_empty();
    if (open || dashed || !pdf) && length != 5 {
        return None;
    }
    let scale = m.a.abs().max(m.b.abs()).max(m.c.abs()).max(m.d.abs());
    let eps = scale * f64::EPSILON * 16.0;
    let diagonal = m.b.abs() <= eps && m.c.abs() <= eps;
    let quarter = m.a.abs() <= eps && m.d.abs() <= eps;
    let det = m.a * m.d - m.b * m.c;
    if (!diagonal && !quarter) || det == 0.0 || !det.is_finite() {
        return None;
    }
    let wx = line_width * (if diagonal { m.a.abs() } else { m.c.abs() }) / 2.0;
    let wy = line_width * (if diagonal { m.d.abs() } else { m.b.abs() }) / 2.0;
    let mut pb = PathBuilder::new();
    let mut dash_clip: Option<Path> = None;

    for chunk in path.chunks_exact(5) {
        let (ax, ay) = match chunk[0] {
            PathSegment::Move { x, y } => (x, y),
            _ => return None,
        };
        let (bx, by) = match chunk[1] {
            PathSegment::Line { x, y } => (x, y),
            _ => return None,
        };
        let (cx, cy) = match chunk[2] {
            PathSegment::Line { x, y } => (x, y),
            _ => return None,
        };
        let (dx, dy) = match chunk[3] {
            PathSegment::Line { x, y } => (x, y),
            _ => return None,
        };
        let pts = [
            m.transform_point(ax, ay),
            m.transform_point(bx, by),
            m.transform_point(cx, cy),
            m.transform_point(dx, dy),
        ];
        let mut min_x = f64::INFINITY;
        let mut min_y = f64::INFINITY;
        let mut max_x = f64::NEG_INFINITY;
        let mut max_y = f64::NEG_INFINITY;
        for (px, py) in pts {
            if !px.is_finite() || !py.is_finite() {
                return None;
            }
            min_x = min_x.min(px);
            min_y = min_y.min(py);
            max_x = max_x.max(px);
            max_y = max_y.max(py);
        }
        if dashed {
            let spans = prepared_dashes?;
            if style.cap != 0
                || style.join != 0
                || style.dash_offset != 0.0
                || style.dash.iter().any(|v| !v.is_finite() || *v <= 0.0)
            {
                return None;
            }
            for edge in 0..4 {
                let p = pts[edge];
                let q = pts[(edge + 1) % 4];
                if (p.0 == q.0) == (p.1 == q.1) {
                    return None;
                }
            }
            let mut db = PathBuilder::new();
            for span in spans {
                let idx = usize::try_from(span.edge).ok()?;
                if idx >= 4 || !(span.length > 0.0) {
                    return None;
                }
                let p = pts[idx];
                let q = pts[(idx + 1) % 4];
                if p.0 == q.0 {
                    let (x0, x1) = pixel_edges(p.0 - wx, p.0 + wx, pdf);
                    let y0 = js_round(p.1 + ((q.1 - p.1) * span.start) / span.length);
                    let y1 = js_round(p.1 + ((q.1 - p.1) * span.end) / span.length);
                    push_rect(&mut db, x0, y0.min(y1), x1 - x0, (y1 - y0).abs());
                } else {
                    let (y0, y1) = pixel_edges(p.1 - wy, p.1 + wy, pdf);
                    let x0 = js_round(p.0 + ((q.0 - p.0) * span.start) / span.length);
                    let x1 = js_round(p.0 + ((q.0 - p.0) * span.end) / span.length);
                    push_rect(&mut db, x0.min(x1), y0, (x1 - x0).abs(), y1 - y0);
                }
                if span.join {
                    let (cx0, cx1) = pixel_edges(q.0 - wx, q.0 + wx, pdf);
                    let (cy0, cy1) = pixel_edges(q.1 - wy, q.1 + wy, pdf);
                    push_rect(&mut db, cx0, cy0, cx1 - cx0, cy1 - cy0);
                }
            }
            dash_clip = db.finish();
        }
        let (left, inner_left) = pixel_edges(min_x - wx, min_x + wx, pdf);
        let (inner_right, right) = pixel_edges(max_x - wx, max_x + wx, pdf);
        let (top, inner_top) = pixel_edges(min_y - wy, min_y + wy, pdf);
        let (inner_bottom, bottom) = pixel_edges(max_y - wy, max_y + wy, pdf);
        push_rect(&mut pb, left, top, right - left, bottom - top);
        if inner_right > inner_left && inner_bottom > inner_top {
            push_rect(
                &mut pb,
                inner_left,
                inner_top,
                inner_right - inner_left,
                inner_bottom - inner_top,
            );
        }
    }
    Some((pb.finish()?, dash_clip))
}

pub(crate) fn bounds_intersect_clip(m: SceneMatrix, bounds: [f64; 4], clip: [i32; 4]) -> bool {
    let corners = [
        m.transform_point(bounds[0], bounds[1]),
        m.transform_point(bounds[2], bounds[1]),
        m.transform_point(bounds[2], bounds[3]),
        m.transform_point(bounds[0], bounds[3]),
    ];
    let mut min_x = f64::INFINITY;
    let mut min_y = f64::INFINITY;
    let mut max_x = f64::NEG_INFINITY;
    let mut max_y = f64::NEG_INFINITY;
    for (x, y) in corners {
        if !x.is_finite() || !y.is_finite() {
            return true;
        }
        min_x = min_x.min(x);
        min_y = min_y.min(y);
        max_x = max_x.max(x);
        max_y = max_y.max(y);
    }
    (max_x.ceil() as i32) > clip[0]
        && (min_x.floor() as i32) < clip[2]
        && (max_y.ceil() as i32) > clip[1]
        && (min_y.floor() as i32) < clip[3]
}

/// Snap an axis-aligned 2-point text rule (underline/strikethrough) to device pixel edges.
pub(crate) fn snapped_text_rule_path(
    m: SceneMatrix,
    path: &[PathSegment],
    line_width: f64,
) -> Option<Path> {
    if !(line_width > 0.0) || path.len() != 2 {
        return None;
    }
    let (ax, ay) = match path[0] {
        PathSegment::Move { x, y } => (x, y),
        _ => return None,
    };
    let (bx, by) = match path[1] {
        PathSegment::Line { x, y } => (x, y),
        _ => return None,
    };
    let p0 = m.transform_point(ax, ay);
    let p1 = m.transform_point(bx, by);
    if !p0.0.is_finite() || !p0.1.is_finite() || !p1.0.is_finite() || !p1.1.is_finite() {
        return None;
    }
    let mut pb = PathBuilder::new();
    if (p0.1 - p1.1).abs() <= 1e-6 && p0.0 != p1.0 {
        let wy = line_width * m.c.hypot(m.d) / 2.0;
        let (top, bottom) = pixel_edges(p0.1 - wy, p0.1 + wy, false);
        let left = p0.0.min(p1.0);
        let right = p0.0.max(p1.0);
        push_rect(&mut pb, left, top, right - left, bottom - top);
        pb.finish()
    } else if (p0.0 - p1.0).abs() <= 1e-6 && p0.1 != p1.1 {
        let wx = line_width * m.a.hypot(m.b) / 2.0;
        let (left, right) = pixel_edges(p0.0 - wx, p0.0 + wx, false);
        let top = p0.1.min(p1.1);
        let bottom = p0.1.max(p1.1);
        push_rect(&mut pb, left, top, right - left, bottom - top);
        pb.finish()
    } else {
        None
    }
}
