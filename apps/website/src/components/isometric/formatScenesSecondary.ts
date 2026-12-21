import {
  assertDisjoint,
  drawRectLines,
  easeBackOut,
  makePalette,
  projectLine,
  rgba,
  type IsoScene,
} from "./formatScenes";
import {
  clamp,
  createEcho,
  createProjector,
  easePower2In,
  easePower3Out,
  lerp,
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
  type Vec2,
  type Vec3,
} from "./isoEngine";

// ---------------------------------------------------------------------------
// PPTX Scene: Slide deck stage + left thumbnail rail + rising 3D chart bars
// ---------------------------------------------------------------------------
export function createPptxScene(svg: SVGSVGElement, accent: string): IsoScene {
  const loop = 3.2;
  const pal = makePalette(accent);
  const proj = createProjector([210, 138]);

  const root = svgEl("g", {}, svg);
  const frameW = 204;
  const frameH = 132;
  const frameZ = 8;

  // Ground shadow
  const shadowPoly = roundedRectXY(-4, -5, -1, frameW + 8, frameH + 8, 12, 6);
  svgEl("path", { d: pathOf(shadowPoly.map((p) => proj.project(p))), fill: "rgba(0,0,0,0.46)" }, root);

  // Base presentation frame slab (smooth rounded corner rim without seam ribs)
  const base = slabPaths(proj, 0, 0, frameW, frameH, 0, frameZ, 11, 6);
  svgEl("path", { d: base.side, fill: pal.boardSide, stroke: "none" }, root);
  svgEl("path", { d: base.sideEdge, fill: "none", stroke: pal.edgeSoft, "stroke-width": 1.05 }, root);
  svgEl("path", { d: base.top, fill: pal.boardTop, stroke: pal.edge, "stroke-width": 1.25 }, root);

  // Left rail: 3 miniature slide thumbnails (disjoint, shifted clear of floating main slide)
  const thumbW = 34;
  const thumbH = 26;
  const thumbX = -73;
  const thumbs = [36, 0, -36].map((cy, idx) => ({
    idx,
    cy,
    x0: thumbX - thumbW / 2,
    x1: thumbX + thumbW / 2,
    y0: cy - thumbH / 2,
    y1: cy + thumbH / 2,
  }));
  assertDisjoint(thumbs, "pptx-thumbs");
  const thumbEls: SVGPathElement[] = [];

  for (const th of paintOrder(thumbs)) {
    const slab = slabPaths(proj, thumbX, th.cy, thumbW, thumbH, frameZ, frameZ + 1.8, 4, 3);
    const el = svgEl(
      "path",
      { d: slab.top, fill: pal.sheetTop, stroke: pal.edgeSoft, "stroke-width": 1.0 },
      root,
    );
    thumbEls[th.idx] = el;
    // Tiny slide line inside thumbnail
    const ln = projectLine(proj, [thumbX - 10, th.cy + 4, frameZ + 2], [thumbX + 10, th.cy + 4, frameZ + 2]);
    const ln2 = projectLine(proj, [thumbX - 10, th.cy - 4, frameZ + 2], [thumbX + 4, th.cy - 4, frameZ + 2]);
    svgEl(
      "path",
      { d: pathMany([ln, ln2], false), fill: "none", stroke: pal.inkLineSoft, "stroke-width": 1.0 },
      root,
    );
  }

  // Main recessed stage well on the right
  const stageCX = 32;
  const stageCY = 0;
  const stageW = 114;
  const stageH = 98;
  const well = roundedRectXY(stageCX, stageCY, frameZ + 0.1, stageW, stageH, 6, 4);
  svgEl(
    "path",
    { d: pathOf(well.map((p) => proj.project(p))), fill: "rgba(3,8,6,0.9)", stroke: pal.edgeSoft, "stroke-width": 0.95 },
    root,
  );

  // Moving shadow beneath floating amber slide card
  const heroShadow = svgEl("path", { d: "", fill: pal.shadow }, root);

  interface PptxPose {
    readonly slideZ: number;
    readonly barScale: readonly [number, number, number];
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly yawAngle: number;
    readonly activeThumb: number;
  }

  const samplePose = (rawT: number, hoverMix: number, tiltX: number, tiltY: number): PptxPose => {
    const t = wrapTime(rawT, loop);
    const liftIn = easePower3Out(phase(t, 0.12, 0.78));
    const liftOut = easePower2In(phase(t, 2.38, 3.0));
    const lifted = liftIn * (1 - liftOut);

    const b1 = easeBackOut(phase(t, 0.55, 1.1), 1.5) * (1 - easePower2In(phase(t, 2.15, 2.65)));
    const b2 = easeBackOut(phase(t, 0.7, 1.25), 1.5) * (1 - easePower2In(phase(t, 2.22, 2.72)));
    const b3 = easeBackOut(phase(t, 0.85, 1.4), 1.5) * (1 - easePower2In(phase(t, 2.28, 2.78)));

    const hoverBoost = hoverMix * 0.25;
    const slideZ = frameZ + 2.4 + lifted * 13 + hoverMix * 7;
    const tiltAngle = lifted * 0.065 + Math.hypot(tiltX, tiltY) * 0.12 * hoverMix;
    const tiltAxis: Vec3 =
      hoverMix > 0.05 && Math.hypot(tiltX, tiltY) > 0.05
        ? [tiltY + 0.25, tiltX + 0.25, 0]
        : [0.85, 0.52, 0];
    const yawAngle = tiltX * 0.045 * hoverMix;

    const activeThumb = t < 1.05 ? 0 : t < 2.15 ? 1 : 2;
    return {
      slideZ,
      barScale: [
        Math.max(0.06, b1 + hoverBoost),
        Math.max(0.06, b2 + hoverBoost),
        Math.max(0.06, b3 + hoverBoost),
      ],
      tiltAxis,
      tiltAngle,
      yawAngle,
      activeThumb,
    };
  };

  interface SlideCopy {
    readonly g: SVGGElement;
    readonly side: SVGPathElement;
    readonly sideEdge: SVGPathElement;
    readonly top: SVGPathElement;
    readonly badge: SVGPathElement;
    readonly headline: SVGPathElement;
    readonly bars: readonly {
      readonly top: SVGPathElement;
      readonly front: SVGPathElement;
      readonly right: SVGPathElement;
    }[];
  }

  // Bar layout in slide-local XY space (validated disjoint, right side clear of headline)
  const chartBars = [
    { cx: 40, cy: -14, maxH: 13, x0: 33, x1: 47, y0: -21, y1: -7 },
    { cx: 57, cy: -14, maxH: 21, x0: 50, x1: 64, y0: -21, y1: -7 },
    { cx: 74, cy: -14, maxH: 30, x0: 67, x1: 81, y0: -21, y1: -7 },
  ];
  assertDisjoint(chartBars, "pptx-chart-bars");
  const orderedBars = paintOrder(chartBars);

  const heroEcho = createEcho<SlideCopy>(
    root,
    (g) => ({
      g,
      side: svgEl("path", { d: "", fill: pal.accentSide, stroke: "none" }, g),
      sideEdge: svgEl("path", { d: "", fill: "none", stroke: pal.accentSoft, "stroke-width": 1.1 }, g),
      top: svgEl("path", { d: "", fill: pal.accentFill, stroke: accent, "stroke-width": 1.5 }, g),
      badge: svgEl("path", { d: "", fill: pal.accentDim, stroke: accent, "stroke-width": 1.0 }, g),
      headline: svgEl("path", { d: "", fill: "none", stroke: "rgba(244,247,245,0.4)", "stroke-width": 1.35 }, g),
      bars: orderedBars.map(() => ({
        top: svgEl("path", { d: "", fill: pal.accentFillStrong, stroke: accent, "stroke-width": 1.2 }, g),
        front: svgEl("path", { d: "", fill: pal.accentSide, stroke: pal.accentSoft, "stroke-width": 0.95 }, g),
        right: svgEl("path", { d: "", fill: pal.accentFill, stroke: pal.accentSoft, "stroke-width": 0.95 }, g),
      })),
    }),
    { shutter: 90, spacing: 1.5, copies: 14 },
  );

  const slideCorners = (p: PptxPose): Vec2[] => {
    const hw = stageW / 2;
    const hh = stageH / 2;
    const pts: Vec3[] = [
      [stageCX - hw, stageCY - hh, p.slideZ + 2.8],
      [stageCX + hw, stageCY - hh, p.slideZ + 2.8],
      [stageCX + hw, stageCY + hh, p.slideZ + 2.8],
      [stageCX - hw, stageCY + hh, p.slideZ + 2.8],
    ];
    return transformPts(pts, [stageCX, stageCY, p.slideZ + 1.4], p.tiltAxis, p.tiltAngle, p.yawAngle).map((pt) =>
      proj.project(pt),
    );
  };

  const drawHero = (layer: SlideCopy, p: PptxPose): void => {
    const thickness = 2.8;
    const poseCfg = {
      pivot: [stageCX, stageCY, p.slideZ + thickness / 2] as Vec3,
      tiltAxis: p.tiltAxis,
      tiltAngle: p.tiltAngle,
      yawAngle: p.yawAngle,
      offset: [0, 0, 0] as Vec3,
    };
    const slab = slabPaths(proj, stageCX, stageCY, stageW, stageH, p.slideZ, p.slideZ + thickness, 6, 5, poseCfg);
    layer.side.setAttribute("d", slab.side);
    layer.sideEdge.setAttribute("d", slab.sideEdge);
    layer.top.setAttribute("d", slab.top);

    const zTop = p.slideZ + thickness + 0.25;
    // Slide badge + headline lines (left half of slide, clear of 3D bars)
    layer.badge.setAttribute("d", drawRectLines(proj, stageCX - 30, stageCY + 28, 28, 9, zTop, 2, poseCfg));
    const h1 = projectLine(proj, [stageCX - 44, stageCY + 10, zTop], [stageCX - 6, stageCY + 10, zTop], poseCfg);
    const h2 = projectLine(proj, [stageCX - 44, stageCY - 2, zTop], [stageCX - 16, stageCY - 2, zTop], poseCfg);
    const h3 = projectLine(proj, [stageCX - 44, stageCY - 14, zTop], [stageCX - 26, stageCY - 14, zTop], poseCfg);
    layer.headline.setAttribute("d", pathMany([h1, h2, h3], false));

    // Extruding 3D column chart bars sitting on the lifted slide card
    orderedBars.forEach((bar, idx) => {
      const h = Math.max(1.8, bar.maxH * (p.barScale[idx] ?? 0.1));
      const baseLocalCenter: Vec3 = [bar.cx, bar.cy, zTop + h / 2];
      const movedCenter = transformPts(
        [baseLocalCenter],
        poseCfg.pivot,
        poseCfg.tiltAxis,
        poseCfg.tiltAngle,
        poseCfg.yawAngle,
      )[0] ?? baseLocalCenter;
      const res = prismFaces(
        proj,
        movedCenter,
        6.5,
        6.5,
        h / 2,
        poseCfg.tiltAxis,
        poseCfg.tiltAngle,
        poseCfg.yawAngle,
      );
      let dTop = "";
      let dFront = "";
      let dRight = "";
      for (const f of res.faces) {
        if (f.kind === "top") dTop += f.d;
        else if (f.kind === "front") dFront += f.d;
        else dRight += f.d;
      }
      const bundle = layer.bars[idx];
      if (!bundle) return;
      bundle.top.setAttribute("d", dTop);
      bundle.front.setAttribute("d", dFront);
      bundle.right.setAttribute("d", dRight);
    });
  };

  return {
    loop,
    render(t, dt, pxPerUnit, echoEnabled, hoverMix, tiltX, tiltY) {
      const cur = samplePose(t, hoverMix, tiltX, tiltY);
      const win = heroEcho.open(echoEnabled) * dt;
      const streak = travel(
        slideCorners(samplePose(t - win * 0.5, hoverMix, tiltX, tiltY)),
        slideCorners(samplePose(t + win * 0.5, hoverMix, tiltX, tiltY)),
        pxPerUnit,
      );

      thumbEls.forEach((el, idx) => {
        const active = idx === cur.activeThumb;
        el.setAttribute("stroke", active ? accent : pal.edgeSoft);
        el.setAttribute("fill", active ? pal.accentFill : pal.sheetTop);
      });

      const lift = Math.max(0, cur.slideZ - frameZ);
      const sc = clamp(1 - lift * 0.005, 0.78, 1);
      const shPoly = roundedRectXY(stageCX - lift * 0.1, stageCY - lift * 0.08, frameZ + 0.2, stageW * sc, stageH * sc, 6, 4);
      heroShadow.setAttribute("d", pathOf(shPoly.map((p) => proj.project(p))));
      heroShadow.setAttribute("fill-opacity", String(clamp(0.62 - lift * 0.01, 0.18, 0.62)));

      heroEcho.paint((layer, u) => {
        drawHero(layer, samplePose(t + u * win, hoverMix, tiltX, tiltY));
      }, streak, echoEnabled);
    },
    destroy() {
      root.remove();
    },
  };
}

// ---------------------------------------------------------------------------
// PDF Scene: Isometric clipboard folio + stylus + floating vector redactions
// ---------------------------------------------------------------------------
export function createPdfScene(svg: SVGSVGElement, accent: string): IsoScene {
  const loop = 3.2;
  const pal = makePalette(accent);
  const proj = createProjector([202, 136]);

  const root = svgEl("g", {}, svg);
  const boardW = 114;
  const boardH = 152;
  const boardZ = 8;

  // Ground shadow
  const shadowPoly = roundedRectXY(-4, -5, -1, boardW + 10, boardH + 8, 11, 5);
  svgEl("path", { d: pathOf(shadowPoly.map((p) => proj.project(p))), fill: "rgba(0,0,0,0.48)" }, root);

  // Stylus pen resting alongside the right edge (+x side of folio)
  const penRes = prismFaces(proj, [70, -6, 3.2], 3.2, 46, 2.8);
  for (const f of penRes.faces) {
    svgEl(
      "path",
      {
        d: f.d,
        fill: f.kind === "top" ? "#0b1512" : "#040908",
        stroke: pal.edge,
        "stroke-width": 1.0,
      },
      root,
    );
  }
  const nibLine = projectLine(proj, [70, -52, 3.2], [70, -62, 1.8]);
  svgEl("path", { d: pathOf(nibLine, false), fill: "none", stroke: pal.accentSoft, "stroke-width": 1.2 }, root);

  // Clipboard folio body (smooth rounded corners without seam ribs)
  const base = slabPaths(proj, 0, 0, boardW, boardH, 0, boardZ, 10, 6);
  svgEl("path", { d: base.side, fill: pal.boardSide, stroke: "none" }, root);
  svgEl("path", { d: base.sideEdge, fill: "none", stroke: pal.edgeSoft, "stroke-width": 1.05 }, root);
  svgEl("path", { d: base.top, fill: pal.boardTop, stroke: pal.edge, "stroke-width": 1.25 }, root);

  // Top metallic binder clip clamp
  const clipRes = prismFaces(proj, [0, 74, boardZ + 4.2], 21, 7, 4.2);
  for (const f of clipRes.faces) {
    svgEl(
      "path",
      {
        d: f.d,
        fill: f.kind === "top" ? "#0d1a16" : "#050c0a",
        stroke: pal.edge,
        "stroke-width": 1.15,
      },
      root,
    );
  }

  // Printed base document wireframe lines
  const pageFrame = roundedRectXY(0, -4, boardZ + 0.15, 92, 122, 5, 4);
  svgEl(
    "path",
    { d: pathOf(pageFrame.map((p) => proj.project(p))), fill: "#07100d", stroke: pal.edgeSoft, "stroke-width": 0.95 },
    root,
  );
  const lineYs = [42, 28, 14, 0, -14, -28, -42];
  const baseLines = lineYs.map((y, idx) =>
    projectLine(proj, [-34, y, boardZ + 0.25], [idx % 2 === 0 ? 32 : 20, y, boardZ + 0.25]),
  );
  svgEl(
    "path",
    { d: pathMany(baseLines, false), fill: "none", stroke: pal.inkLine, "stroke-width": 1.15 },
    root,
  );

  // Three structured crimson annotation/redaction blocks popping up in 3D
  const blocks = [
    { cy: 28, w: 68, h: 12, x0: -34, x1: 34, y0: 22, y1: 34, start: 0.35 },
    { cy: -2, w: 58, h: 12, x0: -34, x1: 24, y0: -8, y1: 4, start: 0.6 },
    { cy: -32, w: 64, h: 12, x0: -34, x1: 30, y0: -38, y1: -26, start: 0.85 },
  ];
  assertDisjoint(blocks, "pdf-redaction-blocks");
  const orderedBlocks = paintOrder(blocks);

  const blockEls = orderedBlocks.map(() => ({
    shadow: svgEl("path", { d: "", fill: pal.shadow }, root),
    top: svgEl("path", { d: "", fill: pal.accentFillStrong, stroke: accent, "stroke-width": 1.35 }, root),
    front: svgEl("path", { d: "", fill: pal.accentSide, stroke: pal.accentSoft, "stroke-width": 0.95 }, root),
    right: svgEl("path", { d: "", fill: pal.accentFill, stroke: pal.accentSoft, "stroke-width": 0.95 }, root),
  }));

  interface PdfScanPose {
    readonly scanY: number;
    readonly planeZ: number;
    readonly tiltAxis: Vec3;
    readonly tiltAngle: number;
    readonly activeAlpha: number;
  }

  const samplePose = (rawT: number, hoverMix: number, tiltX: number, tiltY: number): PdfScanPose => {
    const t = wrapTime(rawT, loop);
    const sweepDown = phase(t, 0.15, 1.85);
    const sweepReset = phase(t, 2.2, 2.95);
    const scanY = sweepReset > 0 ? lerp(-48, 44, sweepReset) : lerp(44, -48, sweepDown);
    const planeZ = boardZ + 12 + hoverMix * 14;
    const tiltAngle = Math.hypot(tiltX, tiltY) * 0.11 * hoverMix;
    const tiltAxis: Vec3 = [tiltY + 0.01, tiltX + 0.01, 0];
    const activeAlpha = sweepReset > 0 ? 1 - sweepReset : 1;
    return { scanY, planeZ, tiltAxis, tiltAngle, activeAlpha };
  };

  interface ScanCopy {
    readonly g: SVGGElement;
    readonly bar: SVGPathElement;
    readonly glow: SVGPathElement;
  }

  const scanEcho = createEcho<ScanCopy>(
    root,
    (g) => ({
      g,
      glow: svgEl("path", { d: "", fill: rgba(accent, 0.14), stroke: "none" }, g),
      bar: svgEl("path", { d: "", fill: "none", stroke: accent, "stroke-width": 2.0 }, g),
    }),
    { shutter: 120, spacing: 1.5, copies: 12 },
  );

  const scanEndpoints = (p: PdfScanPose): Vec2[] => {
    const pts: Vec3[] = [
      [-46, p.scanY, p.planeZ],
      [46, p.scanY, p.planeZ],
    ];
    return transformPts(pts, [0, -4, p.planeZ], p.tiltAxis, p.tiltAngle, 0).map((pt) => proj.project(pt));
  };

  // Hover-reactive floating vector sheet outline
  const vectorFrame = svgEl(
    "path",
    { d: "", fill: "none", stroke: pal.accentSoft, "stroke-width": 1.0, "stroke-dasharray": "4 4" },
    root,
  );

  return {
    loop,
    render(t, dt, pxPerUnit, echoEnabled, hoverMix, tiltX, tiltY) {
      const cur = samplePose(t, hoverMix, tiltX, tiltY);
      const wt = wrapTime(t, loop);

      // Update floating dashed vector-layer boundary on hover
      const framePose = {
        pivot: [0, -4, cur.planeZ] as Vec3,
        tiltAxis: cur.tiltAxis,
        tiltAngle: cur.tiltAngle,
        yawAngle: 0,
        offset: [0, 0, 0] as Vec3,
      };
      vectorFrame.setAttribute(
        "d",
        drawRectLines(proj, 0, -4, 94, 124, cur.planeZ, 5, framePose),
      );
      vectorFrame.setAttribute("stroke-opacity", String(0.2 + hoverMix * 0.65));

      // Pop crimson annotation slabs as the scan bar passes each row
      orderedBlocks.forEach((blk, idx) => {
        const up = easeBackOut(phase(wt, blk.start, blk.start + 0.52), 1.6);
        const down = easePower2In(phase(wt, 2.05 + idx * 0.08, 2.65 + idx * 0.08));
        const lift = clamp(up * (1 - down), 0, 1.15);
        const zElev = boardZ + 1.4 + lift * 13 + hoverMix * 11;
        const thickness = 3.2 + lift * 1.4;

        const shPoly = roundedRectXY((blk.x0 + blk.x1) / 2 - lift * 2, blk.cy - lift * 1.5, boardZ + 0.3, blk.w, blk.h, 2, 2);
        const bundle = blockEls[idx];
        if (!bundle) return;
        bundle.shadow.setAttribute("d", pathOf(shPoly.map((p) => proj.project(p))));
        bundle.shadow.setAttribute("fill-opacity", String(0.18 + lift * 0.38));

        const res = prismFaces(
          proj,
          [(blk.x0 + blk.x1) / 2, blk.cy, zElev + thickness / 2],
          blk.w / 2,
          blk.h / 2,
          thickness / 2,
          cur.tiltAxis,
          cur.tiltAngle,
        );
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

      // Scan bar with Echo motion blur
      const win = scanEcho.open(echoEnabled) * dt;
      const streak = travel(
        scanEndpoints(samplePose(t - win * 0.5, hoverMix, tiltX, tiltY)),
        scanEndpoints(samplePose(t + win * 0.5, hoverMix, tiltX, tiltY)),
        pxPerUnit,
      );

      scanEcho.paint((layer, u) => {
        const sp = samplePose(t + u * win, hoverMix, tiltX, tiltY);
        const pCfg = {
          pivot: [0, -4, sp.planeZ] as Vec3,
          tiltAxis: sp.tiltAxis,
          tiltAngle: sp.tiltAngle,
          yawAngle: 0,
          offset: [0, 0, 0] as Vec3,
        };
        const barPts = projectLine(proj, [-46, sp.scanY, sp.planeZ], [46, sp.scanY, sp.planeZ], pCfg);
        layer.bar.setAttribute("d", pathOf(barPts, false));
        layer.bar.setAttribute("stroke-opacity", String(0.35 + sp.activeAlpha * 0.65));

        const band = drawRectLines(proj, 0, sp.scanY + 6, 90, 11, sp.planeZ - 0.1, 1.5, pCfg);
        layer.glow.setAttribute("d", band);
        layer.glow.setAttribute("fill-opacity", String(sp.activeAlpha * 0.45));
      }, streak, echoEnabled);
    },
    destroy() {
      root.remove();
    },
  };
}
