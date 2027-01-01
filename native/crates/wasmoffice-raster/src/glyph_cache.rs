//! Three-tier glyph cache and zero-dependency TrueType `glyf` outline parser.
//!
//! Design notes:
//! - Parses `head`, `maxp`, `loca`, `glyf` (simple + composite glyphs), and optional `cmap`
//!   (format 12 & 4) directly from TTF bytes in big-endian order.
//! - Integer screen glyph snapping strictly uses `floor()` (NEVER `trunc()`) to avoid
//!   1px seams across tile boundaries and negative coordinates (R08 Finding 2).

use std::collections::{BTreeSet, HashMap, HashSet};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use vello_common::kurbo::{BezPath, PathEl};

use crate::error::RasterError;
use crate::hash::sha256_chunks;

/// Tier 1 key: font-design-space vector outline.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct DesignOutlineKey {
    pub face_id: u64,
    pub face_version: u64,
    pub glyph_id: u32,
    pub var_coords_hash: u64,
}

/// Tier 2 key: size- & hinting-qualified outline.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct HintedOutlineKey {
    pub design: DesignOutlineKey,
    pub px_size_bits: u64,
    pub hinting: bool,
}

/// Tier 3 key: subpixel-phase- & linear-matrix-qualified raster strip entry.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct RasterStripKey {
    pub hinted: HintedOutlineKey,
    pub subpixel_phase: u8,
    pub m_bits: [u64; 4],
}

#[derive(Debug, Clone)]
pub struct GlyphOutlineEntry {
    pub path: Arc<BezPath>,
    pub units_per_em: u16,
    pub bounds: [f64; 4],
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct GlyphCacheStats {
    pub design_entries: usize,
    pub hinted_entries: usize,
    pub raster_entries: usize,
    pub total_entries: usize,
    pub evicted_glyphs: u64,
    pub design_hits: u64,
    pub design_misses: u64,
    pub hinted_hits: u64,
    pub raster_hits: u64,
}

#[derive(Debug, Clone)]
struct TableEntry {
    offset: usize,
    length: usize,
}

#[derive(Debug, Clone)]
struct Fmt12Group {
    start: u32,
    end: u32,
    start_gid: u32,
}

#[derive(Debug, Clone)]
struct Fmt4Seg {
    start_code: u16,
    end_code: u16,
    id_delta: i16,
    id_range_pos: usize,
    id_range_offset: u16,
}

/// Minimal parsed TrueType font with direct `glyf` contour extraction.
#[derive(Debug, Clone)]
pub struct ParsedFont {
    data: Arc<[u8]>,
    pub units_per_em: u16,
    pub num_glyphs: u16,
    index_to_loc_format: i16,
    loca_off: usize,
    glyf_off: usize,
    glyf_len: usize,
    fmt12: Option<Vec<Fmt12Group>>,
    fmt4: Option<Vec<Fmt4Seg>>,
}

#[derive(Clone, Copy)]
struct ContourPoint {
    x: f64,
    y: f64,
    on: bool,
}

#[inline]
fn be_u16(b: &[u8], off: usize) -> Result<u16, RasterError> {
    let s = b
        .get(off..off + 2)
        .ok_or_else(|| RasterError::FontParse(format!("u16 out of bounds at {off}")))?;
    Ok(u16::from_be_bytes([s[0], s[1]]))
}

#[inline]
fn be_i16(b: &[u8], off: usize) -> Result<i16, RasterError> {
    Ok(be_u16(b, off)? as i16)
}

#[inline]
fn be_u32(b: &[u8], off: usize) -> Result<u32, RasterError> {
    let s = b
        .get(off..off + 4)
        .ok_or_else(|| RasterError::FontParse(format!("u32 out of bounds at {off}")))?;
    Ok(u32::from_be_bytes([s[0], s[1], s[2], s[3]]))
}

#[inline]
fn f2dot14(b: &[u8], off: usize) -> Result<f64, RasterError> {
    Ok(f64::from(be_i16(b, off)?) / 16_384.0)
}

impl ParsedFont {
    pub fn from_bytes(bytes: Vec<u8>) -> Result<Self, RasterError> {
        if bytes.len() < 12 {
            return Err(RasterError::FontParse("font shorter than 12 bytes".into()));
        }
        let num_tables = usize::from(be_u16(&bytes, 4)?);
        let dir_end = 12usize
            .checked_add(num_tables * 16)
            .ok_or_else(|| RasterError::FontParse("table directory overflow".into()))?;
        if dir_end > bytes.len() {
            return Err(RasterError::FontParse("truncated table directory".into()));
        }
        let mut tables = HashMap::with_capacity(num_tables);
        for i in 0..num_tables {
            let base = 12 + i * 16;
            let tag = [bytes[base], bytes[base + 1], bytes[base + 2], bytes[base + 3]];
            let offset = be_u32(&bytes, base + 8)? as usize;
            let length = be_u32(&bytes, base + 12)? as usize;
            if offset.checked_add(length).is_none_or(|e| e > bytes.len()) {
                return Err(RasterError::FontParse(format!(
                    "table {:?} exceeds file bounds",
                    std::str::from_utf8(&tag).unwrap_or("????")
                )));
            }
            tables.insert(tag, TableEntry { offset, length });
        }

        let head = tables
            .get(b"head")
            .ok_or_else(|| RasterError::FontParse("missing head table".into()))?;
        let maxp = tables
            .get(b"maxp")
            .ok_or_else(|| RasterError::FontParse("missing maxp table".into()))?;
        let loca = tables
            .get(b"loca")
            .ok_or_else(|| RasterError::FontParse("missing loca table".into()))?;
        let glyf = tables
            .get(b"glyf")
            .ok_or_else(|| RasterError::FontParse("missing glyf table".into()))?;

        let units_per_em = be_u16(&bytes, head.offset + 18)?;
        if units_per_em == 0 {
            return Err(RasterError::FontParse("head.unitsPerEm is 0".into()));
        }
        let index_to_loc_format = be_i16(&bytes, head.offset + 50)?;
        let num_glyphs = be_u16(&bytes, maxp.offset + 4)?;

        let (fmt12, fmt4) = if let Some(cmap) = tables.get(b"cmap") {
            parse_cmap(&bytes, cmap)?
        } else {
            (None, None)
        };

        Ok(Self {
            data: Arc::from(bytes),
            units_per_em,
            num_glyphs,
            index_to_loc_format,
            loca_off: loca.offset,
            glyf_off: glyf.offset,
            glyf_len: glyf.length,
            fmt12,
            fmt4,
        })
    }

    /// Resolve a Unicode scalar value to a TrueType glyph id (0 if unmapped).
    pub fn glyph_id_for_char(&self, ch: char) -> u32 {
        let cp = ch as u32;
        if let Some(groups) = &self.fmt12 {
            let mut lo = 0usize;
            let mut hi = groups.len();
            while lo < hi {
                let mid = (lo + hi) / 2;
                let g = &groups[mid];
                if cp < g.start {
                    hi = mid;
                } else if cp > g.end {
                    lo = mid + 1;
                } else {
                    return g.start_gid + (cp - g.start);
                }
            }
            return 0;
        }
        if let Some(segs) = &self.fmt4
            && cp <= 0xFFFF
        {
            let cp16 = cp as u16;
            for s in segs {
                if cp16 < s.start_code {
                    return 0;
                }
                if cp16 <= s.end_code {
                    if s.id_range_offset == 0 {
                        return u32::from(cp16.wrapping_add(s.id_delta as u16));
                    }
                    let addr = s.id_range_pos
                        + usize::from(s.id_range_offset)
                        + usize::from(cp16 - s.start_code) * 2;
                    if let Ok(val) = be_u16(&self.data, addr) {
                        return if val == 0 {
                            0
                        } else {
                            u32::from(val.wrapping_add(s.id_delta as u16))
                        };
                    }
                    return 0;
                }
            }
        }
        0
    }

    fn glyf_range(&self, gid: u32) -> Result<Option<(usize, usize)>, RasterError> {
        if gid >= u32::from(self.num_glyphs) {
            return Err(RasterError::FontParse(format!(
                "glyph id {gid} >= numGlyphs {}",
                self.num_glyphs
            )));
        }
        let g = gid as usize;
        let (o0, o1) = if self.index_to_loc_format == 0 {
            let a = usize::from(be_u16(&self.data, self.loca_off + g * 2)?) * 2;
            let b = usize::from(be_u16(&self.data, self.loca_off + (g + 1) * 2)?) * 2;
            (a, b)
        } else {
            let a = be_u32(&self.data, self.loca_off + g * 4)? as usize;
            let b = be_u32(&self.data, self.loca_off + (g + 1) * 4)? as usize;
            (a, b)
        };
        if o1 <= o0 || o1 > self.glyf_len {
            return Ok(None);
        }
        Ok(Some((self.glyf_off + o0, self.glyf_off + o1)))
    }

    /// Extract a glyph's TrueType outline in font design units (Y-up) as a `BezPath`.
    pub fn extract_outline(&self, gid: u32) -> Result<GlyphOutlineEntry, RasterError> {
        let mut contours = Vec::new();
        let mut bounds = [0.0f64; 4];
        self.collect_contours(gid, 0, [1.0, 0.0, 0.0, 1.0, 0.0, 0.0], &mut contours, &mut bounds)?;
        let path = contours_to_bezpath(&contours);
        Ok(GlyphOutlineEntry {
            path: Arc::new(path),
            units_per_em: self.units_per_em,
            bounds,
        })
    }

    fn collect_contours(
        &self,
        gid: u32,
        depth: usize,
        mat: [f64; 6],
        out: &mut Vec<Vec<ContourPoint>>,
        root_bounds: &mut [f64; 4],
    ) -> Result<(), RasterError> {
        if depth > 8 {
            return Err(RasterError::FontParse("composite glyph depth > 8".into()));
        }
        let Some((start, end)) = self.glyf_range(gid)? else {
            return Ok(());
        };
        let b = &self.data;
        let num_contours = be_i16(b, start)?;
        if depth == 0 {
            *root_bounds = [
                f64::from(be_i16(b, start + 2)?),
                f64::from(be_i16(b, start + 4)?),
                f64::from(be_i16(b, start + 6)?),
                f64::from(be_i16(b, start + 8)?),
            ];
        }
        if num_contours == 0 {
            return Ok(());
        }
        if num_contours > 0 {
            let nc = num_contours as usize;
            let mut pos = start + 10;
            let mut end_pts = Vec::with_capacity(nc);
            for _ in 0..nc {
                end_pts.push(usize::from(be_u16(b, pos)?));
                pos += 2;
            }
            let total_pts = end_pts.last().copied().unwrap_or(0) + 1;
            let instr_len = usize::from(be_u16(b, pos)?);
            pos += 2 + instr_len;
            if pos > end {
                return Err(RasterError::FontParse("truncated glyph instructions".into()));
            }

            let mut flags = Vec::with_capacity(total_pts);
            while flags.len() < total_pts {
                let f = *b
                    .get(pos)
                    .ok_or_else(|| RasterError::FontParse("truncated glyph flags".into()))?;
                pos += 1;
                flags.push(f);
                if (f & 0x08) != 0 {
                    let rep = usize::from(
                        *b.get(pos)
                            .ok_or_else(|| RasterError::FontParse("truncated flag repeat".into()))?,
                    );
                    pos += 1;
                    for _ in 0..rep {
                        if flags.len() < total_pts {
                            flags.push(f);
                        }
                    }
                }
            }

            let mut xs = Vec::with_capacity(total_pts);
            let mut x = 0i32;
            for &f in &flags {
                if (f & 0x02) != 0 {
                    let dx = i32::from(
                        *b.get(pos)
                            .ok_or_else(|| RasterError::FontParse("truncated x byte".into()))?,
                    );
                    pos += 1;
                    x += if (f & 0x10) != 0 { dx } else { -dx };
                } else if (f & 0x10) == 0 {
                    x += i32::from(be_i16(b, pos)?);
                    pos += 2;
                }
                xs.push(x);
            }

            let mut ys = Vec::with_capacity(total_pts);
            let mut y = 0i32;
            for &f in &flags {
                if (f & 0x04) != 0 {
                    let dy = i32::from(
                        *b.get(pos)
                            .ok_or_else(|| RasterError::FontParse("truncated y byte".into()))?,
                    );
                    pos += 1;
                    y += if (f & 0x20) != 0 { dy } else { -dy };
                } else if (f & 0x20) == 0 {
                    y += i32::from(be_i16(b, pos)?);
                    pos += 2;
                }
                ys.push(y);
            }

            let mut p_start = 0usize;
            for &p_end in &end_pts {
                if p_end >= total_pts || p_end < p_start {
                    return Err(RasterError::FontParse("invalid contour end index".into()));
                }
                let mut pts = Vec::with_capacity(p_end - p_start + 1);
                for i in p_start..=p_end {
                    let px = f64::from(xs[i]);
                    let py = f64::from(ys[i]);
                    pts.push(ContourPoint {
                        x: mat[0] * px + mat[2] * py + mat[4],
                        y: mat[1] * px + mat[3] * py + mat[5],
                        on: (flags[i] & 0x01) != 0,
                    });
                }
                if !pts.is_empty() {
                    out.push(pts);
                }
                p_start = p_end + 1;
            }
            Ok(())
        } else {
            // Composite glyph.
            let mut pos = start + 10;
            let mut more = true;
            while more && pos + 4 <= end {
                let flags = be_u16(b, pos)?;
                let comp_gid = u32::from(be_u16(b, pos + 2)?);
                pos += 4;
                let (arg1, arg2) = if (flags & 0x0001) != 0 {
                    let a1 = if (flags & 0x0002) != 0 {
                        f64::from(be_i16(b, pos)?)
                    } else {
                        f64::from(be_u16(b, pos)?)
                    };
                    let a2 = if (flags & 0x0002) != 0 {
                        f64::from(be_i16(b, pos + 2)?)
                    } else {
                        f64::from(be_u16(b, pos + 2)?)
                    };
                    pos += 4;
                    (a1, a2)
                } else {
                    let s1 = *b
                        .get(pos)
                        .ok_or_else(|| RasterError::FontParse("truncated comp arg1".into()))?;
                    let s2 = *b
                        .get(pos + 1)
                        .ok_or_else(|| RasterError::FontParse("truncated comp arg2".into()))?;
                    pos += 2;
                    if (flags & 0x0002) != 0 {
                        (f64::from(s1 as i8), f64::from(s2 as i8))
                    } else {
                        (f64::from(s1), f64::from(s2))
                    }
                };
                let (mut a, mut mb, mut c, mut d) = (1.0, 0.0, 0.0, 1.0);
                if (flags & 0x0008) != 0 {
                    let s = f2dot14(b, pos)?;
                    a = s;
                    d = s;
                    pos += 2;
                } else if (flags & 0x0040) != 0 {
                    a = f2dot14(b, pos)?;
                    d = f2dot14(b, pos + 2)?;
                    pos += 4;
                } else if (flags & 0x0080) != 0 {
                    a = f2dot14(b, pos)?;
                    mb = f2dot14(b, pos + 2)?;
                    c = f2dot14(b, pos + 4)?;
                    d = f2dot14(b, pos + 6)?;
                    pos += 8;
                }
                let (tx, ty) = if (flags & 0x0002) != 0 {
                    (arg1, arg2)
                } else {
                    (0.0, 0.0)
                };
                let sub_mat = [
                    mat[0] * a + mat[2] * mb,
                    mat[1] * a + mat[3] * mb,
                    mat[0] * c + mat[2] * d,
                    mat[1] * c + mat[3] * d,
                    mat[0] * tx + mat[2] * ty + mat[4],
                    mat[1] * tx + mat[3] * ty + mat[5],
                ];
                self.collect_contours(comp_gid, depth + 1, sub_mat, out, root_bounds)?;
                more = (flags & 0x0020) != 0;
            }
            Ok(())
        }
    }
}

type ParsedCmap = (Option<Vec<Fmt12Group>>, Option<Vec<Fmt4Seg>>);

fn parse_cmap(bytes: &[u8], cmap: &TableEntry) -> Result<ParsedCmap, RasterError> {
    let num_subtables = usize::from(be_u16(bytes, cmap.offset + 2)?);
    let mut fmt12_off: Option<usize> = None;
    let mut fmt4_off: Option<usize> = None;
    for i in 0..num_subtables {
        let rec = cmap.offset + 4 + i * 8;
        let platform = be_u16(bytes, rec)?;
        let encoding = be_u16(bytes, rec + 2)?;
        let is_unicode = platform == 0 || (platform == 3 && (encoding == 1 || encoding == 10));
        if !is_unicode {
            continue;
        }
        let sub_off = cmap.offset + be_u32(bytes, rec + 4)? as usize;
        if sub_off + 2 > bytes.len() {
            continue;
        }
        let format = be_u16(bytes, sub_off)?;
        if format == 12 && (platform == 3 || fmt12_off.is_none()) {
            fmt12_off = Some(sub_off);
        } else if format == 4 && (platform == 3 || fmt4_off.is_none()) {
            fmt4_off = Some(sub_off);
        }
    }
    let fmt12 = if let Some(off) = fmt12_off {
        let n = be_u32(bytes, off + 12)? as usize;
        let mut groups = Vec::with_capacity(n.min(4096));
        for i in 0..n {
            let g = off + 16 + i * 12;
            groups.push(Fmt12Group {
                start: be_u32(bytes, g)?,
                end: be_u32(bytes, g + 4)?,
                start_gid: be_u32(bytes, g + 8)?,
            });
        }
        Some(groups)
    } else {
        None
    };
    let fmt4 = if let Some(off) = fmt4_off {
        let seg_count_x2 = usize::from(be_u16(bytes, off + 6)?);
        let seg_count = seg_count_x2 / 2;
        let end_off = off + 14;
        let start_off = end_off + seg_count_x2 + 2;
        let delta_off = start_off + seg_count_x2;
        let range_off = delta_off + seg_count_x2;
        let mut segs = Vec::with_capacity(seg_count);
        for i in 0..seg_count {
            let id_range_pos = range_off + i * 2;
            segs.push(Fmt4Seg {
                start_code: be_u16(bytes, start_off + i * 2)?,
                end_code: be_u16(bytes, end_off + i * 2)?,
                id_delta: be_i16(bytes, delta_off + i * 2)?,
                id_range_pos,
                id_range_offset: be_u16(bytes, id_range_pos)?,
            });
        }
        Some(segs)
    } else {
        None
    };
    Ok((fmt12, fmt4))
}

fn contours_to_bezpath(contours: &[Vec<ContourPoint>]) -> BezPath {
    let mut bp = BezPath::new();
    for pts in contours {
        let n = pts.len();
        if n == 0 {
            continue;
        }
        let (start_pt, start_idx, count) = if pts[0].on {
            (pts[0], 1, n - 1)
        } else if pts[n - 1].on {
            (pts[n - 1], 0, n)
        } else {
            (
                ContourPoint {
                    x: (pts[n - 1].x + pts[0].x) * 0.5,
                    y: (pts[n - 1].y + pts[0].y) * 0.5,
                    on: true,
                },
                0,
                n,
            )
        };
        bp.move_to((start_pt.x, start_pt.y));
        let mut off: Option<ContourPoint> = None;
        for k in 0..count {
            let pt = pts[(start_idx + k) % n];
            if pt.on {
                if let Some(ctrl) = off.take() {
                    bp.quad_to((ctrl.x, ctrl.y), (pt.x, pt.y));
                } else {
                    bp.line_to((pt.x, pt.y));
                }
            } else {
                if let Some(ctrl) = off {
                    let mx = (ctrl.x + pt.x) * 0.5;
                    let my = (ctrl.y + pt.y) * 0.5;
                    bp.quad_to((ctrl.x, ctrl.y), (mx, my));
                }
                off = Some(pt);
            }
        }
        if let Some(ctrl) = off {
            bp.quad_to((ctrl.x, ctrl.y), (start_pt.x, start_pt.y));
        }
        bp.close_path();
    }
    bp
}

/// Snap glyph coordinates using `floor()` (NEVER `trunc()`) to eliminate tile-boundary seams.
#[inline]
pub fn snap_glyph_xy(x: f64, y: f64, integer_snap: bool) -> (f64, f64) {
    if integer_snap {
        (x.floor(), y.floor())
    } else {
        (x, y)
    }
}

/// Quantize fractional X position into 4 subpixel phases `[0..3]`.
#[inline]
pub fn subpixel_phase_x(x: f64) -> u8 {
    (((x - x.floor()) * 4.0).floor() as i32 & 3) as u8
}

/// Three-tier glyph cache storing design outlines, hinted outlines, and raster-strip metadata.
#[derive(Default)]
pub struct GlyphCache {
    fonts: HashMap<(u64, u64), ParsedFont>,
    font_fingerprints: HashMap<(u64, u64), [u8; 32]>,
    outline_backed_faces: HashSet<(u64, u64)>,
    outline_fingerprints: HashMap<DesignOutlineKey, [u8; 32]>,
    design_cache: HashMap<DesignOutlineKey, GlyphOutlineEntry>,
    design_ticks: HashMap<DesignOutlineKey, u64>,
    hinted_cache: HashMap<HintedOutlineKey, Arc<BezPath>>,
    hinted_ticks: HashMap<HintedOutlineKey, u64>,
    raster_cache: HashMap<RasterStripKey, u64>,
    raster_ticks: HashMap<RasterStripKey, u64>,
    access_tick: u64,
    evicted_glyphs: u64,
    design_hits: u64,
    design_misses: u64,
    hinted_hits: u64,
    raster_hits: u64,
}

impl GlyphCache {
    pub fn new() -> Self {
        Self::default()
    }

    fn next_tick(&mut self) -> u64 {
        self.access_tick = self.access_tick.wrapping_add(1);
        self.access_tick
    }

    pub fn total_entries(&self) -> usize {
        self.design_cache.len() + self.hinted_cache.len() + self.raster_cache.len()
    }

    pub fn register_font_ttf(
        &mut self,
        face_id: u64,
        face_version: u64,
        bytes: Vec<u8>,
    ) -> Result<(), RasterError> {
        let key = (face_id, face_version);
        if self.outline_backed_faces.contains(&key) {
            return Err(RasterError::ResourceConflict(format!(
                "face ({face_id}, {face_version}) already has explicit glyph outlines; cannot bind TTF"
            )));
        }
        let fp = sha256_chunks(&[&bytes]);
        if let Some(&existing_fp) = self.font_fingerprints.get(&key) {
            if existing_fp != fp {
                return Err(RasterError::ResourceConflict(format!(
                    "font ({face_id}, {face_version}) already registered with different bytes"
                )));
            }
            if self.fonts.contains_key(&key) {
                return Ok(());
            }
        }
        let font = ParsedFont::from_bytes(bytes)?;
        self.font_fingerprints.insert(key, fp);
        self.fonts.insert(key, font);
        Ok(())
    }

    pub fn has_font(&self, face_id: u64, face_version: u64) -> bool {
        self.fonts.contains_key(&(face_id, face_version))
    }

    pub fn font(&self, face_id: u64, face_version: u64) -> Option<&ParsedFont> {
        self.fonts.get(&(face_id, face_version))
    }

    pub fn register_glyph_outline(
        &mut self,
        key: DesignOutlineKey,
        path: BezPath,
        units_per_em: u16,
    ) -> Result<(), RasterError> {
        if self
            .font_fingerprints
            .contains_key(&(key.face_id, key.face_version))
        {
            return Err(RasterError::ResourceConflict(format!(
                "font ({}, {}) is backed by immutable TTF; cannot override with explicit glyph outline",
                key.face_id, key.face_version
            )));
        }
        let fp = outline_fingerprint(&path, units_per_em);
        if let Some(&existing_fp) = self.outline_fingerprints.get(&key) {
            if existing_fp != fp {
                return Err(RasterError::ResourceConflict(format!(
                    "glyph outline ({}, {}, {}, {}) already registered with different path",
                    key.face_id, key.face_version, key.glyph_id, key.var_coords_hash
                )));
            }
            if self.design_cache.contains_key(&key) {
                let tick = self.next_tick();
                self.design_ticks.insert(key, tick);
                return Ok(());
            }
        }
        let bbox = path_bounds(&path);
        let tick = self.next_tick();
        self.outline_backed_faces
            .insert((key.face_id, key.face_version));
        self.outline_fingerprints.insert(key, fp);
        self.design_cache.insert(
            key,
            GlyphOutlineEntry {
                path: Arc::new(path),
                units_per_em: units_per_em.max(1),
                bounds: bbox,
            },
        );
        self.design_ticks.insert(key, tick);
        Ok(())
    }

    pub fn has_glyph(&self, face_id: u64, face_version: u64, glyph_id: u32) -> bool {
        let key = DesignOutlineKey {
            face_id,
            face_version,
            glyph_id,
            var_coords_hash: 0,
        };
        if self.design_cache.contains_key(&key) {
            return true;
        }
        self.fonts
            .get(&(face_id, face_version))
            .is_some_and(|f| glyph_id < u32::from(f.num_glyphs))
    }

    /// Resolve a glyph through all 3 cache tiers (Tier 1 design -> Tier 2 hinted -> Tier 3 strip).
    #[allow(clippy::too_many_arguments)]
    pub fn resolve_glyph(
        &mut self,
        face_id: u64,
        face_version: u64,
        glyph_id: u32,
        px_size: f64,
        hinting: bool,
        subpixel_phase: u8,
        linear_mat: [f64; 4],
    ) -> Option<GlyphOutlineEntry> {
        let tick = self.next_tick();
        let dkey = DesignOutlineKey {
            face_id,
            face_version,
            glyph_id,
            var_coords_hash: 0,
        };
        let entry = if let Some(hit) = self.design_cache.get(&dkey) {
            self.design_hits += 1;
            self.design_ticks.insert(dkey, tick);
            hit.clone()
        } else {
            self.design_misses += 1;
            let font = self.fonts.get(&(face_id, face_version))?;
            let extracted = font.extract_outline(glyph_id).ok()?;
            self.design_cache.insert(dkey, extracted.clone());
            self.design_ticks.insert(dkey, tick);
            extracted
        };

        let hkey = HintedOutlineKey {
            design: dkey,
            px_size_bits: px_size.to_bits(),
            hinting,
        };
        if let std::collections::hash_map::Entry::Vacant(e) = self.hinted_cache.entry(hkey) {
            e.insert(entry.path.clone());
        } else {
            self.hinted_hits += 1;
        }
        self.hinted_ticks.insert(hkey, tick);

        let rkey = RasterStripKey {
            hinted: hkey,
            subpixel_phase: subpixel_phase & 3,
            m_bits: [
                linear_mat[0].to_bits(),
                linear_mat[1].to_bits(),
                linear_mat[2].to_bits(),
                linear_mat[3].to_bits(),
            ],
        };
        if let Some(count) = self.raster_cache.get_mut(&rkey) {
            *count += 1;
            self.raster_hits += 1;
        } else {
            self.raster_cache.insert(rkey, 1);
        }
        self.raster_ticks.insert(rkey, tick);

        Some(entry)
    }

    /// Evict LRU glyph entries (tier 3 -> tier 2 -> non-active tier 1) until within budget.
    pub fn reconcile(&mut self, max_entries: usize, active_glyphs: &BTreeSet<(u64, u64, u32)>) {
        if self.total_entries() <= max_entries {
            return;
        }
        let mut excess = self.total_entries() - max_entries;

        if excess > 0 && !self.raster_cache.is_empty() {
            let mut keys: Vec<(u64, RasterStripKey)> = self
                .raster_cache
                .keys()
                .map(|&k| (self.raster_ticks.get(&k).copied().unwrap_or(0), k))
                .collect();
            keys.sort_by_key(|&(t, k)| (t, k));
            for (_, k) in keys {
                if excess == 0 {
                    break;
                }
                if self.raster_cache.remove(&k).is_some() {
                    self.raster_ticks.remove(&k);
                    self.evicted_glyphs = self.evicted_glyphs.saturating_add(1);
                    excess -= 1;
                }
            }
        }

        if excess > 0 && !self.hinted_cache.is_empty() {
            let mut keys: Vec<(u64, HintedOutlineKey)> = self
                .hinted_cache
                .keys()
                .map(|&k| (self.hinted_ticks.get(&k).copied().unwrap_or(0), k))
                .collect();
            keys.sort_by_key(|&(t, k)| (t, k));
            for (_, k) in keys {
                if excess == 0 {
                    break;
                }
                if self.hinted_cache.remove(&k).is_some() {
                    self.hinted_ticks.remove(&k);
                    self.evicted_glyphs = self.evicted_glyphs.saturating_add(1);
                    excess -= 1;
                }
            }
        }

        if excess > 0 && !self.design_cache.is_empty() {
            let mut keys: Vec<(u64, DesignOutlineKey)> = self
                .design_cache
                .keys()
                .filter(|k| !active_glyphs.contains(&(k.face_id, k.face_version, k.glyph_id)))
                .map(|&k| (self.design_ticks.get(&k).copied().unwrap_or(0), k))
                .collect();
            keys.sort_by_key(|&(t, k)| (t, k));
            for (_, k) in keys {
                if excess == 0 {
                    break;
                }
                if self.design_cache.remove(&k).is_some() {
                    self.design_ticks.remove(&k);
                    self.evicted_glyphs = self.evicted_glyphs.saturating_add(1);
                    excess -= 1;
                }
            }
        }
    }

    pub fn stats(&self) -> GlyphCacheStats {
        let total_entries = self.total_entries();
        GlyphCacheStats {
            design_entries: self.design_cache.len(),
            hinted_entries: self.hinted_cache.len(),
            raster_entries: self.raster_cache.len(),
            total_entries,
            evicted_glyphs: self.evicted_glyphs,
            design_hits: self.design_hits,
            design_misses: self.design_misses,
            hinted_hits: self.hinted_hits,
            raster_hits: self.raster_hits,
        }
    }
}

fn canonical_f64(v: f64) -> [u8; 8] {
    (if v == 0.0 { 0.0f64 } else { v }).to_le_bytes()
}

fn outline_fingerprint(path: &BezPath, units_per_em: u16) -> [u8; 32] {
    let mut encoded = Vec::with_capacity(path.elements().len() * 17);
    for el in path.elements() {
        match *el {
            PathEl::MoveTo(p) => {
                encoded.push(0);
                encoded.extend_from_slice(&canonical_f64(p.x));
                encoded.extend_from_slice(&canonical_f64(p.y));
            }
            PathEl::LineTo(p) => {
                encoded.push(1);
                encoded.extend_from_slice(&canonical_f64(p.x));
                encoded.extend_from_slice(&canonical_f64(p.y));
            }
            PathEl::QuadTo(p1, p2) => {
                encoded.push(2);
                for v in [p1.x, p1.y, p2.x, p2.y] {
                    encoded.extend_from_slice(&canonical_f64(v));
                }
            }
            PathEl::CurveTo(p1, p2, p3) => {
                encoded.push(3);
                for v in [p1.x, p1.y, p2.x, p2.y, p3.x, p3.y] {
                    encoded.extend_from_slice(&canonical_f64(v));
                }
            }
            PathEl::ClosePath => encoded.push(4),
        }
    }
    sha256_chunks(&[&units_per_em.to_le_bytes(), &encoded])
}

fn path_bounds(bp: &BezPath) -> [f64; 4] {
    use vello_common::kurbo::Shape;
    let bb = bp.bounding_box();
    [bb.x0, bb.y0, bb.x1, bb.y1]
}
