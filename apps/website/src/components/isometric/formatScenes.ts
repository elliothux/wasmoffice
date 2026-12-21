import type { FormatId } from "../../i18n/types";
import {
  clamp,
  createEcho,
  createProjector,
  easeBackOut,
  easePower2In,
  easePower2InOut,
  easePower3Out,
  easeSineOut,
  lerp,
  overlaps,
  paintOrder,
  pathMany,
  pathOf,
  phase,
  prismFaces,
  roundedRectXY,
  slabPaths,
  svgEl,
  transformPts,
  travel,
  wrapTime,
  type FootprintItem,
  type Projector,
  type Vec2,
  type Vec3,
} from "./isoEngine";

export interface IsoScene {
  readonly loop: number;
  render(
    t: number,
    dt: number,
    pxPerUnit: number,
    echoEnabled: boolean,
    hoverMix: number,
    tiltX: number,
    tiltY: number,
  ): void;
  destroy(): void;
}

export interface IsoPalette {
  readonly accent: string;
  readonly accentFill: string;
  readonly accentFillStrong: string;
  readonly accentSide: string;
  readonly accentSoft: string;
  readonly accentDim: string;
  readonly boardTop: string;
  readonly boardSide: string;
  readonly sheetTop: string;
  readonly edge: string;
  readonly edgeSoft: string;
  readonly inkLine: string;
  readonly inkLineSoft: string;
  readonly shadow: string;
}

export function hexToRgb(hex: string): readonly [number, number, number] {
  const clean = hex.replace("#", "");
  const num = Number.parseInt(clean.length === 3 ? clean.replace(/(.)/g, "$1$1") : clean, 16);
  return [(num >> 16) & 255, (num >> 8) & 255, num & 255];
}

export function rgba(hex: string, alpha: number): string {
  const [r, g, b] = hexToRgb(hex);
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

export function mixObsidian(hex: string, amount: number, base: readonly [number, number, number] = [6, 14, 11]): string {
  const [r, g, b] = hexToRgb(hex);
  const mr = Math.round(lerp(base[0], r, amount));
  const mg = Math.round(lerp(base[1], g, amount));
  const mb = Math.round(lerp(base[2], b, amount));
  return `rgb(${mr}, ${mg}, ${mb})`;
}

export function makePalette(accent: string): IsoPalette {
  return {
    accent,
    accentFill: mixObsidian(accent, 0.16),
    accentFillStrong: mixObsidian(accent, 0.28),
    accentSide: mixObsidian(accent, 0.1),
    accentSoft: rgba(accent, 0.42),
    accentDim: rgba(accent, 0.18),
    boardTop: "#060e0b",
    boardSide: "#030706",
    sheetTop: "#091310",
    edge: "rgba(244, 247, 245, 0.24)",
    edgeSoft: "rgba(244, 247, 245, 0.12)",
    inkLine: "rgba(244, 247, 245, 0.2)",
    inkLineSoft: "rgba(244, 247, 245, 0.09)",
    shadow: "rgba(0, 0, 0, 0.56)",
  };
}

export function assertDisjoint(items: readonly FootprintItem[], name: string): void {
  const bad = overlaps(items, 0.01);
  if (bad.length > 0 && import.meta.env.DEV) {
    throw new Error(`Overlapping isometric footprints in ${name}: ${bad.length} pairs`);
  }
}

export function projectLine(
  proj: Projector,
  p0: Vec3,
  p1: Vec3,
  pose?: {
    readonly pivot: Vec3;
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly yawAngle: number;
    readonly offset: Vec3;
  },
): Vec2[] {
  const pts = pose
    ? transformPts([p0, p1], pose.pivot, pose.tiltAxis, pose.tiltAngle, pose.yawAngle, pose.offset)
    : [p0, p1];
  const a = pts[0] ?? p0;
  const b = pts[1] ?? p1;
  return [proj.project(a), proj.project(b)];
}

export function drawRectLines(
  proj: Projector,
  cx: number,
  cy: number,
  w: number,
  h: number,
  z: number,
  r: number,
  pose?: {
    readonly pivot: Vec3;
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly yawAngle: number;
    readonly offset: Vec3;
  },
): string {
  const raw = roundedRectXY(cx, cy, z, w, h, r, 4);
  const moved = pose
    ? transformPts(raw, pose.pivot, pose.tiltAxis, pose.tiltAngle, pose.yawAngle, pose.offset)
    : raw;
  return pathOf(moved.map((p) => proj.project(p)), true);
}

// ---------------------------------------------------------------------------
// XLSX Scene: Isometric 4x4 grid slab + hopping emerald cell + KPI spark bars
// ---------------------------------------------------------------------------
interface CellDef extends FootprintItem {
  readonly col: number;
  readonly row: number;
  readonly cx: number;
  readonly cy: number;
}

export function createXlsxScene(svg: SVGSVGElement, accent: string): IsoScene {
  const loop = 3.2;
  const pal = makePalette(accent);
  const proj = createProjector([210, 134]);

  const root = svgEl("g", {}, svg);
  const boardW = 192;
  const boardH = 142;
  const boardZ = 9;

  // Ground shadow
  const shadowSlab = roundedRectXY(-4, -5, -1, boardW + 8, boardH + 8, 12, 5);
  svgEl("path", { d: pathOf(shadowSlab.map((p) => proj.project(p))), fill: "rgba(0,0,0,0.45)" }, root);

  // Outer board slab (fill without internal seam strokes, crisp outer silhouette edge)
  const base = slabPaths(proj, 0, 0, boardW, boardH, 0, boardZ, 11, 6);
  svgEl("path", { d: base.side, fill: pal.boardSide, stroke: "none" }, root);
  svgEl("path", { d: base.sideEdge, fill: "none", stroke: pal.edgeSoft, "stroke-width": 1.1 }, root);
  svgEl("path", { d: base.top, fill: pal.boardTop, stroke: pal.edge, "stroke-width": 1.25 }, root);

  // Subtle recessed inner frame
  const innerFrame = slabPaths(proj, 0, 0, boardW - 14, boardH - 14, boardZ, boardZ, 6, 4);
  svgEl("path", { d: innerFrame.top, fill: "none", stroke: pal.edgeSoft, "stroke-width": 0.9 }, root);

  // Build 4x4 cell grid (validated disjoint, painted back-to-front)
  const cols = 4;
  const rows = 4;
  const gridW = 160;
  const gridH = 110;
  const gap = 5;
  const cellW = (gridW - gap * (cols - 1)) / cols;
  const cellH = (gridH - gap * (rows - 1)) / rows;
  const startX = -gridW / 2;
  const startY = gridH / 2;

  const cells: CellDef[] = [];
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      const x0 = startX + c * (cellW + gap);
      const x1 = x0 + cellW;
      const y1 = startY - r * (cellH + gap);
      const y0 = y1 - cellH;
      cells.push({
        col: c,
        row: r,
        x0,
        x1,
        y0,
        y1,
        cx: (x0 + x1) / 2,
        cy: (y0 + y1) / 2,
      });
    }
  }
  assertDisjoint(cells, "xlsx-cells");
  const orderedCells = paintOrder(cells);

  const cellHighlightPaths = new Map<string, SVGPathElement>();
  const glyphGroup = svgEl("g", {}, root);

  for (const cell of orderedCells) {
    const poly = roundedRectXY(cell.cx, cell.cy, boardZ + 0.1, cellW, cellH, 3.2, 3);
    const d = pathOf(poly.map((p) => proj.project(p)));
    const isHeader = cell.row === 0;
    const p = svgEl(
      "path",
      {
        d,
        fill: isHeader ? "rgba(244,247,245,0.035)" : "rgba(4,12,9,0.7)",
        stroke: isHeader ? pal.edge : pal.edgeSoft,
        "stroke-width": isHeader ? 1.0 : 0.9,
      },
      glyphGroup,
    );
    cellHighlightPaths.set(`${cell.col},${cell.row}`, p);

    // Inner data dash inside cell (except summary corner cell reserved for 3D spark bars)
    if (!(cell.col === 3 && cell.row === 1)) {
      const dashLen = cell.col === 0 ? cellW * 0.48 : cellW * (0.36 + ((cell.col * 3 + cell.row) % 3) * 0.12);
      const dash = projectLine(
        proj,
        [cell.cx - dashLen / 2, cell.cy, boardZ + 0.2],
        [cell.cx + dashLen / 2, cell.cy, boardZ + 0.2],
      );
      svgEl(
        "path",
        {
          d: pathOf(dash, false),
          fill: "none",
          stroke: isHeader ? "rgba(244,247,245,0.22)" : pal.inkLineSoft,
          "stroke-width": isHeader ? 1.3 : 1.0,
        },
        glyphGroup,
      );
    }
  }

  // Row/col crosshair guide layer beneath floating hero cell
  const crosshairPath = svgEl(
    "path",
    { d: "", fill: "none", stroke: pal.accentDim, "stroke-width": 1.1 },
    root,
  );

  // Dynamic moving cast shadow beneath hopping active cell
  const heroShadow = svgEl("path", { d: "", fill: pal.shadow }, root);

  // Corner KPI 3-bar mini prism inside cell (3, 1)
  const kpiCell = cells.find((c) => c.col === 3 && c.row === 1)!;
  const barSpecs = [
    { offsetX: -10, maxH: 13 },
    { offsetX: 0, maxH: 22 },
    { offsetX: 10, maxH: 31 },
  ].map((spec, idx) => ({
    ...spec,
    idx,
    x0: kpiCell.cx + spec.offsetX - 3.3,
    x1: kpiCell.cx + spec.offsetX + 3.3,
    y0: kpiCell.cy - 4,
    y1: kpiCell.cy + 4,
  }));
  assertDisjoint(barSpecs, "xlsx-bars");
  const orderedBars = paintOrder(barSpecs);
  const barGroup = svgEl("g", {}, root);
  const barPaths = orderedBars.map(() => ({
    top: svgEl("path", { d: "", fill: pal.accentFillStrong, stroke: accent, "stroke-width": 1.15 }, barGroup),
    front: svgEl("path", { d: "", fill: pal.accentSide, stroke: pal.accentSoft, "stroke-width": 0.9 }, barGroup),
    right: svgEl("path", { d: "", fill: pal.accentFill, stroke: pal.accentSoft, "stroke-width": 0.9 }, barGroup),
  }));

  // Active cell hopping stops: (1,1) -> (2,2) -> (1,3) -> (1,1)
  const stops: readonly (readonly [number, number])[] = [
    [1, 1],
    [2, 2],
    [0, 2],
  ];
  const getStopCenter = (idx: number): readonly [number, number] => {
    const stop = stops[((idx % stops.length) + stops.length) % stops.length] ?? [1, 1];
    const [sc, sr] = stop;
    const match = cells.find((c) => c.col === sc && c.row === sr);
    return match ? [match.cx, match.cy] : [0, 0];
  };

  interface ActiveCellPose {
    readonly cx: number;
    readonly cy: number;
    readonly z: number;
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly activeStop: number;
    readonly pulse: number;
  }

  const samplePose = (rawT: number, hoverMix: number, tiltX: number, tiltY: number): ActiveCellPose => {
    const t = wrapTime(rawT, loop);
    const segLen = loop / stops.length;
    const segIdx = Math.floor(t / segLen);
    const local = (t - segIdx * segLen) / segLen;

    const a = getStopCenter(segIdx);
    const b = getStopCenter(segIdx + 1);
    const moveStart = 0.24;
    const moveEnd = 0.68;

    let cx = a[0];
    let cy = a[1];
    let z = boardZ + 2 + hoverMix * 5.5;
    let tiltAngle = 0;
    let tiltAxis: Vec3 = [1, 0, 0];
    let pulse = 0;

    if (local >= moveStart && local <= moveEnd) {
      const p = (local - moveStart) / (moveEnd - moveStart);
      const pe = easePower2InOut(p);
      cx = lerp(a[0], b[0], pe);
      cy = lerp(a[1], b[1], pe);
      const hopH = 21 + hoverMix * 4;
      z = boardZ + 2 + hoverMix * 5.5 + 4 * hopH * p * (1 - p);

      const dx = b[0] - a[0];
      const dy = b[1] - a[1];
      const len = Math.hypot(dx, dy) || 1;
      tiltAxis = [-dy / len, dx / len, 0];
      tiltAngle = Math.sin(p * Math.PI) * 0.26;
      pulse = Math.sin(p * Math.PI);
    } else if (local > moveEnd) {
      cx = b[0];
      cy = b[1];
      const settle = phase(local, moveEnd, 0.92);
      const bounce = Math.sin(settle * Math.PI) * (1 - settle) * 3.8;
      z = boardZ + 2.2 + hoverMix * 7.5 + bounce;
      pulse = 1 - easeSineOut(settle);
    }

    // Subtle pointer-reactive tilt when hovered
    if (hoverMix > 0.01) {
      const ptrAngle = Math.hypot(tiltX, tiltY) * 0.14 * hoverMix;
      if (ptrAngle > 0.002 && Math.abs(tiltAngle) < 0.05) {
        tiltAxis = [tiltY, tiltX, 0];
        tiltAngle += ptrAngle;
      }
    }

    return {
      cx,
      cy,
      z,
      tiltAxis,
      tiltAngle,
      activeStop: local >= (moveStart + moveEnd) / 2 ? (segIdx + 1) % stops.length : segIdx % stops.length,
      pulse,
    };
  };

  interface CellCopy {
    readonly g: SVGGElement;
    readonly side: SVGPathElement;
    readonly sideEdge: SVGPathElement;
    readonly top: SVGPathElement;
    readonly inner: SVGPathElement;
    readonly corners: SVGPathElement;
  }

  const heroEcho = createEcho<CellCopy>(
    root,
    (g) => ({
      g,
      side: svgEl("path", { d: "", fill: pal.accentSide, stroke: "none" }, g),
      sideEdge: svgEl("path", { d: "", fill: "none", stroke: pal.accentSoft, "stroke-width": 1.1 }, g),
      top: svgEl("path", { d: "", fill: pal.accentFillStrong, stroke: accent, "stroke-width": 1.5 }, g),
      inner: svgEl("path", { d: "", fill: "none", stroke: pal.accentSoft, "stroke-width": 0.9 }, g),
      corners: svgEl("path", { d: "", fill: "none", stroke: "#f4f7f5", "stroke-width": 1.3 }, g),
    }),
    { shutter: 90, spacing: 1.5, copies: 14 },
  );

  const cellTopCorners = (p: ActiveCellPose): Vec2[] => {
    const hw = cellW / 2;
    const hh = cellH / 2;
    const pts: Vec3[] = [
      [p.cx - hw, p.cy - hh, p.z + 4.5],
      [p.cx + hw, p.cy - hh, p.z + 4.5],
      [p.cx + hw, p.cy + hh, p.z + 4.5],
      [p.cx - hw, p.cy + hh, p.z + 4.5],
    ];
    return transformPts(pts, [p.cx, p.cy, p.z + 2.2], p.tiltAxis, p.tiltAngle, 0).map((pt) => proj.project(pt));
  };

  const drawHero = (layer: CellCopy, p: ActiveCellPose): void => {
    const thickness = 4.6;
    const poseCfg = {
      pivot: [p.cx, p.cy, p.z + thickness / 2] as Vec3,
      tiltAxis: p.tiltAxis,
      tiltAngle: p.tiltAngle,
      yawAngle: 0,
      offset: [0, 0, 0] as Vec3,
    };
    const slab = slabPaths(proj, p.cx, p.cy, cellW + 1.5, cellH + 1.5, p.z, p.z + thickness, 3.6, 4, poseCfg);
    layer.side.setAttribute("d", slab.side);
    layer.sideEdge.setAttribute("d", slab.sideEdge);
    layer.top.setAttribute("d", slab.top);

    const inset = drawRectLines(proj, p.cx, p.cy, cellW - 8, cellH - 8, p.z + thickness + 0.1, 1.8, poseCfg);
    layer.inner.setAttribute("d", inset);

    // Crisp corner brackets like an active spreadsheet selector
    const s = 4;
    const hw = cellW / 2 + 0.5;
    const hh = cellH / 2 + 0.5;
    const zTop = p.z + thickness + 0.25;
    const tick = (ax: number, ay: number, dx: number, dy: number): Vec2[] => {
      const moved = transformPts(
        [
          [p.cx + ax, p.cy + ay + dy, zTop],
          [p.cx + ax, p.cy + ay, zTop],
          [p.cx + ax + dx, p.cy + ay, zTop],
        ],
        poseCfg.pivot,
        poseCfg.tiltAxis,
        poseCfg.tiltAngle,
        0,
      );
      return moved.map((pt) => proj.project(pt));
    };
    layer.corners.setAttribute(
      "d",
      pathMany([
        tick(-hw, -hh, s, s),
        tick(hw, -hh, -s, s),
        tick(hw, hh, -s, -s),
        tick(-hw, hh, s, -s),
      ], false),
    );
  };

  return {
    loop,
    render(t, dt, pxPerUnit, echoEnabled, hoverMix, tiltX, tiltY) {
      const cur = samplePose(t, hoverMix, tiltX, tiltY);
      const win = heroEcho.open(echoEnabled) * dt;
      const pBefore = samplePose(t - win * 0.5, hoverMix, tiltX, tiltY);
      const pAfter = samplePose(t + win * 0.5, hoverMix, tiltX, tiltY);
      const streak = travel(cellTopCorners(pBefore), cellTopCorners(pAfter), pxPerUnit);

      // Update crosshair & active cell surface tint
      const [activeCol, activeRow] = stops[cur.activeStop] ?? [1, 1];
      for (const cell of orderedCells) {
        const node = cellHighlightPaths.get(`${cell.col},${cell.row}`);
        if (!node) continue;
        const onLine = cell.col === activeCol || cell.row === activeRow;
        const isCurrent = cell.col === activeCol && cell.row === activeRow;
        node.setAttribute(
          "stroke",
          isCurrent
            ? pal.accentSoft
            : onLine && hoverMix > 0.05
              ? rgba(accent, 0.14 + 0.18 * hoverMix)
              : cell.row === 0
                ? pal.edge
                : pal.edgeSoft,
        );
      }

      const activeCell = cells.find((c) => c.col === activeCol && c.row === activeRow)!;
      const rowLine = projectLine(
        proj,
        [startX, activeCell.cy, boardZ + 0.3],
        [startX + gridW, activeCell.cy, boardZ + 0.3],
      );
      const colLine = projectLine(
        proj,
        [activeCell.cx, startY, boardZ + 0.3],
        [activeCell.cx, startY - gridH, boardZ + 0.3],
      );
      crosshairPath.setAttribute("d", pathMany([rowLine, colLine], false));
      crosshairPath.setAttribute("stroke-opacity", String(0.32 + hoverMix * 0.52));

      // Grounded cast shadow scales slightly with elevation
      const lift = Math.max(0, cur.z - boardZ);
      const shadowScale = clamp(1 - lift * 0.008, 0.68, 1);
      const shadowPoly = roundedRectXY(
        cur.cx - lift * 0.12,
        cur.cy - lift * 0.1,
        boardZ + 0.25,
        (cellW + 2) * shadowScale,
        (cellH + 2) * shadowScale,
        3.5,
        3,
      );
      heroShadow.setAttribute("d", pathOf(shadowPoly.map((p) => proj.project(p))));
      heroShadow.setAttribute("fill-opacity", String(clamp(0.65 - lift * 0.011, 0.18, 0.65)));

      // Paint active hopping cell with Echo motion blur only during fast hops
      heroEcho.paint((layer, u) => {
        drawHero(layer, samplePose(t + u * win, hoverMix, tiltX, tiltY));
      }, streak, echoEnabled);

      // Update corner 3D KPI bars in sync with stops + hover boost
      const wt = wrapTime(t, loop);
      orderedBars.forEach((bar, i) => {
        const wave = 0.52 + 0.48 * Math.sin((wt / loop) * Math.PI * 2 - bar.idx * 0.65);
        const h = Math.max(2.5, bar.maxH * (0.45 + 0.55 * wave) + hoverMix * 9);
        const res = prismFaces(
          proj,
          [kpiCell.cx + bar.offsetX, kpiCell.cy, boardZ + 0.3 + h / 2],
          3.1,
          3.7,
          h / 2,
        );
        const bundle = barPaths[i];
        if (!bundle) return;
        let dTop = "";
        let dFront = "";
        let dRight = "";
        for (const f of res.faces) {
          if (f.kind === "top") dTop += f.d;
          else if (f.kind === "front") dFront += f.d;
          else dRight += f.d;
        }
        bundle.top.setAttribute("d", dTop);
        bundle.front.setAttribute("d", dFront);
        bundle.right.setAttribute("d", dRight);
      });
    },
    destroy() {
      root.remove();
    },
  };
}

// ---------------------------------------------------------------------------
// DOCX Scene: Stacked isometric sheets + floating cobalt page with live scan
// ---------------------------------------------------------------------------
export function createDocxScene(svg: SVGSVGElement, accent: string): IsoScene {
  const loop = 3.2;
  const pal = makePalette(accent);
  const proj = createProjector([210, 138]);

  const root = svgEl("g", {}, svg);
  const sheetW = 108;
  const sheetH = 148;

  // Ground shadow
  const shadowPoly = roundedRectXY(-5, -5, -1, sheetW + 10, sheetH + 10, 10, 5);
  svgEl("path", { d: pathOf(shadowPoly.map((p) => proj.project(p))), fill: "rgba(0,0,0,0.48)" }, root);

  // Sheet 0 (bottom static base)
  const s0 = slabPaths(proj, -6, -6, sheetW, sheetH, 0, 3.2, 8, 6);
  svgEl("path", { d: s0.side, fill: pal.boardSide, stroke: "none" }, root);
  svgEl("path", { d: s0.sideEdge, fill: "none", stroke: pal.edgeSoft, "stroke-width": 1.0 }, root);
  svgEl("path", { d: s0.top, fill: pal.boardTop, stroke: pal.edgeSoft, "stroke-width": 1.1 }, root);

  // Sheet 1 (middle layer, gently lifts on hover)
  const midSide = svgEl("path", { d: "", fill: pal.boardSide, stroke: "none" }, root);
  const midSideEdge = svgEl("path", { d: "", fill: "none", stroke: pal.edgeSoft, "stroke-width": 1.0 }, root);
  const midTop = svgEl("path", { d: "", fill: pal.sheetTop, stroke: pal.edge, "stroke-width": 1.15 }, root);
  const midLines = svgEl("path", { d: "", fill: "none", stroke: pal.inkLineSoft, "stroke-width": 1.0 }, root);

  // Dynamic cast shadow on middle sheet under hero page
  const heroShadow = svgEl("path", { d: "", fill: pal.shadow }, root);

  interface DocPose {
    readonly midZ: number;
    readonly heroZ: number;
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly yawAngle: number;
    readonly scanRow: number;
  }

  const samplePose = (rawT: number, hoverMix: number, tiltX: number, tiltY: number): DocPose => {
    const t = wrapTime(rawT, loop);
    const liftP = easePower3Out(phase(t, 0.15, 0.85));
    const lowerP = easePower2In(phase(t, 2.25, 2.95));
    const liftAmt = liftP * (1 - lowerP);

    const floatWave = Math.sin((t / loop) * Math.PI * 2) * 1.8 * liftAmt;
    const midZ = 7 + hoverMix * 5 + liftAmt * 3;
    const heroZ = midZ + 6 + liftAmt * 15 + floatWave + hoverMix * 8;

    const basePitch = 0.08 * liftAmt;
    const tiltAngle = basePitch + Math.hypot(tiltX, tiltY) * 0.14 * hoverMix;
    const tiltAxis: Vec3 =
      hoverMix > 0.05 && Math.hypot(tiltX, tiltY) > 0.05
        ? [tiltY + 0.35, tiltX + 0.35, 0]
        : [0.92, 0.38, 0];
    const yawAngle = Math.sin(t * ((Math.PI * 2) / loop)) * 0.045 * liftAmt + tiltX * 0.06 * hoverMix;

    // Active paragraph highlight sweeps smoothly across rows 0..4 while lifted
    const scanP = phase(t, 0.65, 2.35);
    const scanRow = scanP * 4;

    return { midZ, heroZ, tiltAxis, tiltAngle, yawAngle, scanRow };
  };

  interface DocHeroCopy {
    readonly g: SVGGElement;
    readonly side: SVGPathElement;
    readonly sideEdge: SVGPathElement;
    readonly top: SVGPathElement;
    readonly header: SVGPathElement;
    readonly lines: SVGPathElement;
    readonly activeBand: SVGPathElement;
    readonly chip: SVGPathElement;
  }

  const heroEcho = createEcho<DocHeroCopy>(
    root,
    (g) => ({
      g,
      side: svgEl("path", { d: "", fill: pal.accentSide, stroke: "none" }, g),
      sideEdge: svgEl("path", { d: "", fill: "none", stroke: pal.accentSoft, "stroke-width": 1.1 }, g),
      top: svgEl("path", { d: "", fill: pal.accentFill, stroke: accent, "stroke-width": 1.5 }, g),
      header: svgEl("path", { d: "", fill: pal.accentDim, stroke: accent, "stroke-width": 1.05 }, g),
      lines: svgEl("path", { d: "", fill: "none", stroke: "rgba(244,247,245,0.34)", "stroke-width": 1.15 }, g),
      activeBand: svgEl("path", { d: "", fill: rgba(accent, 0.2), stroke: pal.accentSoft, "stroke-width": 1.0 }, g),
      chip: svgEl("path", { d: "", fill: pal.accentFillStrong, stroke: accent, "stroke-width": 1.15 }, g),
    }),
    { shutter: 90, spacing: 1.5, copies: 14 },
  );

  const heroTopCorners = (p: DocPose): Vec2[] => {
    const hw = sheetW / 2;
    const hh = sheetH / 2;
    const pts: Vec3[] = [
      [-hw, -hh, p.heroZ + 2.6],
      [hw, -hh, p.heroZ + 2.6],
      [hw, hh, p.heroZ + 2.6],
      [-hw, hh, p.heroZ + 2.6],
    ];
    return transformPts(pts, [0, 0, p.heroZ + 1.3], p.tiltAxis, p.tiltAngle, p.yawAngle).map((pt) =>
      proj.project(pt),
    );
  };

  const drawHero = (layer: DocHeroCopy, p: DocPose): void => {
    const thickness = 2.6;
    const poseCfg = {
      pivot: [0, 0, p.heroZ + thickness / 2] as Vec3,
      tiltAxis: p.tiltAxis,
      tiltAngle: p.tiltAngle,
      yawAngle: p.yawAngle,
      offset: [4, 4, 0] as Vec3,
    };

    const slab = slabPaths(proj, 0, 0, sheetW, sheetH, p.heroZ, p.heroZ + thickness, 8, 6, poseCfg);
    layer.side.setAttribute("d", slab.side);
    layer.sideEdge.setAttribute("d", slab.sideEdge);
    layer.top.setAttribute("d", slab.top);

    const zTop = p.heroZ + thickness + 0.25;
    // Header title bar
    layer.header.setAttribute(
      "d",
      drawRectLines(proj, -10, 46, 54, 10, zTop, 2, poseCfg),
    );

    // 5 re-projected text lines
    const lineYs = [24, 9, -6, -21, -36];
    const lineWs = [74, 70, 62, 72, 48];
    const segs: Vec2[][] = [];
    for (let i = 0; i < lineYs.length; i++) {
      const ly = lineYs[i] ?? 0;
      const lw = lineWs[i] ?? 60;
      segs.push(
        projectLine(proj, [-37, ly, zTop], [-37 + lw, ly, zTop], poseCfg),
      );
    }
    layer.lines.setAttribute("d", pathMany(segs, false));

    // Active paragraph highlight band gliding down rows 0..4
    const scanY = lerp(24, -36, p.scanRow / 4);
    layer.activeBand.setAttribute("d", drawRectLines(proj, -2, scanY, 82, 11, zTop - 0.05, 2, poseCfg));

    // Small inline review chip anchored top-right of the document
    layer.chip.setAttribute("d", drawRectLines(proj, 29, 46, 16, 10, zTop + 0.1, 2.2, poseCfg));
  };

  return {
    loop,
    render(t, dt, pxPerUnit, echoEnabled, hoverMix, tiltX, tiltY) {
      const cur = samplePose(t, hoverMix, tiltX, tiltY);
      const win = heroEcho.open(echoEnabled) * dt;
      const streak = travel(
        heroTopCorners(samplePose(t - win * 0.5, hoverMix, tiltX, tiltY)),
        heroTopCorners(samplePose(t + win * 0.5, hoverMix, tiltX, tiltY)),
        pxPerUnit,
      );

      // Middle sheet
      const midSlab = slabPaths(proj, -1, -1, sheetW, sheetH, cur.midZ, cur.midZ + 2.4, 8, 6);
      midSide.setAttribute("d", midSlab.side);
      midSideEdge.setAttribute("d", midSlab.sideEdge);
      midTop.setAttribute("d", midSlab.top);
      const mLines: Vec2[][] = [];
      for (const y of [40, 24, 8, -8, -24]) {
        mLines.push(projectLine(proj, [-38, y, cur.midZ + 2.6], [30, y, cur.midZ + 2.6]));
      }
      midLines.setAttribute("d", pathMany(mLines, false));

      // Moving shadow on middle sheet
      const gap = Math.max(0, cur.heroZ - (cur.midZ + 2.4));
      const sc = clamp(1 - gap * 0.005, 0.78, 1);
      const shPoly = roundedRectXY(
        -gap * 0.12,
        -gap * 0.12,
        cur.midZ + 2.55,
        sheetW * sc,
        sheetH * sc,
        8,
        4,
      );
      heroShadow.setAttribute("d", pathOf(shPoly.map((p) => proj.project(p))));
      heroShadow.setAttribute("fill-opacity", String(clamp(0.6 - gap * 0.009, 0.14, 0.6)));

      heroEcho.paint((layer, u) => {
        drawHero(layer, samplePose(t + u * win, hoverMix, tiltX, tiltY));
      }, streak, echoEnabled);
    },
    destroy() {
      root.remove();
    },
  };
}

export function createFormatIsoScene(
  svg: SVGSVGElement,
  formatId: FormatId,
  accent: string,
  factories: {
    readonly createPptxScene: (svg: SVGSVGElement, accent: string) => IsoScene;
    readonly createPdfScene: (svg: SVGSVGElement, accent: string) => IsoScene;
  },
): IsoScene {
  switch (formatId) {
    case "xlsx":
      return createXlsxScene(svg, accent);
    case "docx":
      return createDocxScene(svg, accent);
    case "pptx":
      return factories.createPptxScene(svg, accent);
    case "pdf":
      return factories.createPdfScene(svg, accent);
  }
}

export { easeBackOut };
