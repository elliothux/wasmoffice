import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
  ChartTileCache,
  MAX_CHART_NESTING_DEPTH,
  executeFlatSceneRgba,
  estimateSceneLayerPeakBytes,
} from "./index.js";

const ODC2_MAGIC = 0x3243444f;

class SceneBuilder {
  private words: number[] = [];
  private pool: number[] = [];
  private strings = new Map<string, number>();
  private encoder = new TextEncoder();

  i32(v: number): void {
    const buf = new ArrayBuffer(4);
    new DataView(buf).setInt32(0, v, true);
    this.words.push(...new Uint8Array(buf));
  }

  f32(v: number): void {
    const buf = new ArrayBuffer(4);
    new DataView(buf).setFloat32(0, v, true);
    this.words.push(...new Uint8Array(buf));
  }

  f64(v: number): void {
    const buf = new ArrayBuffer(8);
    new DataView(buf).setFloat64(0, v, true);
    this.words.push(...new Uint8Array(buf));
  }

  bool(v: boolean): void {
    this.i32(v ? 1 : 0);
  }

  num(v: number): void {
    this.f32(v);
  }

  rect(x: number, y: number, w: number, h: number): void {
    this.num(x);
    this.num(y);
    this.num(w);
    this.num(h);
  }

  matrix(
    a: number,
    b: number,
    c: number,
    d: number,
    e: number,
    f: number,
  ): void {
    this.num(a);
    this.num(b);
    this.num(c);
    this.num(d);
    this.num(e);
    this.num(f);
  }

  strId(s: string): number {
    const existing = this.strings.get(s);
    if (existing !== undefined) return existing;
    const id = this.strings.size;
    this.strings.set(s, id);
    const bytes = this.encoder.encode(s);
    const lenBuf = new ArrayBuffer(4);
    new DataView(lenBuf).setInt32(0, bytes.byteLength, true);
    this.pool.push(...new Uint8Array(lenBuf), ...bytes);
    return id;
  }

  str(s: string): void {
    this.i32(this.strId(s));
  }

  bytes(data: readonly number[]): void {
    this.i32(data.length);
    for (const b of data) this.words.push(b & 0xff);
  }

  stops(list: readonly [number, string, number][]): void {
    this.i32(list.length);
    for (const [pos, color, op] of list) {
      this.num(pos);
      this.str(color);
      this.num(op);
    }
  }

  noShading(): void {
    this.i32(-1);
  }

  path(
    segs: readonly {
      op: "move" | "line" | "cubic" | "close";
      pts?: readonly number[];
    }[],
  ): void {
    this.i32(segs.length);
    for (const seg of segs) {
      if (seg.op === "move") {
        this.i32(0);
        this.num(seg.pts![0]!);
        this.num(seg.pts![1]!);
      } else if (seg.op === "line") {
        this.i32(1);
        this.num(seg.pts![0]!);
        this.num(seg.pts![1]!);
      } else if (seg.op === "cubic") {
        this.i32(2);
        for (const p of seg.pts!) this.num(p);
      } else {
        this.i32(3);
      }
    }
  }

  paintPath(
    segs: readonly {
      op: "move" | "line" | "cubic" | "close";
      pts?: readonly number[];
    }[],
    fill: string,
    stroke: string,
    lineWidth: number,
    geometry = "",
    nonRect = false,
  ): void {
    this.path(segs);
    this.str(fill);
    this.str(stroke);
    this.num(lineWidth);
    this.str(geometry);
    this.bool(nonRect);
  }

  nested(fn: (b: SceneBuilder) => number): void {
    const saved = this.words;
    this.words = [];
    const count = fn(this);
    const body = this.words;
    this.words = saved;
    const total = body.length + 4;
    this.i32(total);
    this.i32(count);
    this.words.push(...body);
  }

  emitFillRect(
    x: number,
    y: number,
    w: number,
    h: number,
    color: string,
    screenFractional = false,
  ): void {
    this.i32(0);
    this.rect(x, y, w, h);
    this.str(color);
    this.bool(screenFractional);
  }

  emitStrokeRect(
    x: number,
    y: number,
    w: number,
    h: number,
    color: string,
    lineWidth: number,
    screenFractional = false,
  ): void {
    this.i32(4);
    this.rect(x, y, w, h);
    this.str(color);
    this.num(lineWidth);
    this.bool(screenFractional);
  }

  emitGlyphs(
    x: number,
    y: number,
    color: string,
    upem: number,
    scale: number,
    glyphs: readonly [string, number, number][],
    bounds?: readonly [number, number, number, number],
  ): void {
    this.i32(5);
    this.num(x);
    this.num(y);
    this.str(color);
    this.i32(glyphs.length);
    this.i32(glyphs.length);
    this.i32(upem);
    if (bounds) {
      this.bool(true);
      for (const b of bounds) this.i32(b);
    } else {
      this.bool(false);
    }
    this.num(0);
    this.num(scale);
    this.num(scale);
    for (const [outline, gx, gy] of glyphs) {
      this.str(outline);
      this.num(gx);
      this.num(gy);
    }
  }

  emitStyle(blend = 0, fillAlpha = 1, strokeAlpha = 1): void {
    this.i32(10);
    this.num(fillAlpha);
    this.num(strokeAlpha);
    this.bool(false);
    this.i32(0);
    this.i32(0);
    this.num(10);
    this.i32(0);
    this.num(0);
    this.i32(blend);
  }

  emitClipRect(x: number, y: number, w: number, h: number): void {
    this.i32(9);
    this.rect(x, y, w, h);
    this.noShading();
  }

  emitTransform(
    a: number,
    b: number,
    c: number,
    d: number,
    e: number,
    f: number,
  ): void {
    this.i32(8);
    this.matrix(a, b, c, d, e, f);
  }

  emitPixelCenters(): void {
    this.i32(11);
  }

  emitIntegerScreenGlyphs(): void {
    this.i32(12);
  }

  emitRestore(): void {
    this.i32(13);
  }

  emitLayer(opacity: number, fn: (b: SceneBuilder) => number): void {
    this.i32(16);
    this.num(opacity);
    this.nested(fn);
  }

  emitChartTile(key: string, fn: (b: SceneBuilder) => number): void {
    this.i32(19);
    this.str(key);
    this.nested(fn);
  }

  build(
    width: number,
    height: number,
    buildCmds: (b: SceneBuilder) => number,
    strokeRaster = 0,
    glyphRaster = 0,
    backingClip = false,
  ): Uint8Array {
    this.words = [];
    this.pool = [];
    this.strings.clear();
    const cmdCount = buildCmds(this);
    const cmds = this.words;
    const reg: number[] = [];
    const pushF64 = (arr: number[], v: number) => {
      const buf = new ArrayBuffer(8);
      new DataView(buf).setFloat64(0, v, true);
      arr.push(...new Uint8Array(buf));
    };
    const pushI32 = (arr: number[], v: number) => {
      const buf = new ArrayBuffer(4);
      new DataView(buf).setInt32(0, v, true);
      arr.push(...new Uint8Array(buf));
    };
    pushF64(reg, width);
    pushF64(reg, height);
    pushI32(reg, strokeRaster);
    pushI32(reg, glyphRaster);
    pushI32(reg, backingClip ? 1 : 0);
    pushI32(reg, cmdCount);
    reg.push(...cmds);

    const dir: number[] = [];
    pushI32(dir, 0);
    const headerBytes = 32;
    const dirOff = headerBytes + reg.length;
    const poolOff = dirOff + dir.length;
    const out: number[] = [];
    pushI32(out, ODC2_MAGIC);
    pushI32(out, 1);
    pushI32(out, poolOff);
    pushI32(out, this.strings.size);
    pushI32(out, 0);
    pushI32(out, poolOff);
    pushI32(out, dirOff);
    pushI32(out, headerBytes);
    out.push(...reg, ...dir, ...this.pool);
    return new Uint8Array(out);
  }
}

function diffPixels(a: Uint8Array, b: Uint8Array): number {
  let diff = 0;
  for (let i = 0; i < a.length; i += 4) {
    if (
      a[i] !== b[i] ||
      a[i + 1] !== b[i + 1] ||
      a[i + 2] !== b[i + 2] ||
      a[i + 3] !== b[i + 3]
    ) {
      diff++;
    }
  }
  return diff;
}

describe("ODC2 raster parity", () => {
  it("toggles integerScreenGlyphs and pixelCenters on non-integer glyphs and restores cleanly", () => {
    const outlines = new Map([["box", "M 0 0 L 10 0 L 10 10 L 0 10 Z"]]);
    const buildGlyphScene = (mode: "baseline" | "toggled" | "pixelCenters") =>
      new SceneBuilder().build(
        64,
        64,
        (b) => {
          b.emitClipRect(0, 0, 64, 64);
          let count = 1;
          if (mode === "toggled") {
            b.emitClipRect(0, 0, 64, 64);
            b.emitIntegerScreenGlyphs();
            b.emitGlyphs(0, 0, "000000", 10, 1, [["box", 10.75, 10.75]]);
            b.emitRestore();
            b.emitGlyphs(0, 0, "ff0000", 10, 1, [["box", 30.75, 10.75]]);
            count += 5;
          } else if (mode === "pixelCenters") {
            b.emitClipRect(0, 0, 64, 64);
            b.emitIntegerScreenGlyphs();
            b.emitPixelCenters();
            b.emitGlyphs(0, 0, "000000", 10, 1, [["box", 10.75, 10.75]]);
            b.emitRestore();
            b.emitGlyphs(0, 0, "ff0000", 10, 1, [["box", 30.75, 10.75]]);
            count += 6;
          } else {
            b.emitGlyphs(0, 0, "000000", 10, 1, [["box", 10.75, 10.75]]);
            b.emitGlyphs(0, 0, "ff0000", 10, 1, [["box", 30.75, 10.75]]);
            count += 2;
          }
          b.emitRestore();
          return count + 1;
        },
        0,
        1, // fractional glyphRaster
      );

    const baseline = executeFlatSceneRgba(buildGlyphScene("baseline"), {
      outlines,
    });
    const toggled = executeFlatSceneRgba(buildGlyphScene("toggled"), {
      outlines,
    });
    const pixelCenters = executeFlatSceneRgba(buildGlyphScene("pixelCenters"), {
      outlines,
    });
    try {
      // Compare left glyph (x=10..22) and right glyph (x=30..42)
      const regionDiff = (
        a: Uint8Array,
        b: Uint8Array,
        x0: number,
        x1: number,
      ): number => {
        let count = 0;
        for (let y = 0; y < 64; y++) {
          for (let x = x0; x < x1; x++) {
            const idx = (y * 64 + x) * 4;
            if (
              a[idx] !== b[idx] ||
              a[idx + 1] !== b[idx + 1] ||
              a[idx + 2] !== b[idx + 2]
            ) {
              count++;
            }
          }
        }
        return count;
      };
      // integerScreenGlyphs truncates 10.75 -> 10 while fractional keeps 10.75.
      assert.ok(regionDiff(baseline.rgba, toggled.rgba, 8, 24) > 0);
      // restore reverts back to fractional mode for the second glyph.
      assert.equal(regionDiff(baseline.rgba, toggled.rgba, 28, 44), 0);
      // pixelCenters overrides integerScreenGlyphs to fractional rounding and restores.
      assert.ok(regionDiff(toggled.rgba, pixelCenters.rgba, 8, 24) > 0);
      assert.equal(regionDiff(baseline.rgba, pixelCenters.rgba, 28, 44), 0);
    } finally {
      baseline.release();
      toggled.release();
      pixelCenters.release();
    }
  });

  it("consumes strokeRaster modes and screenFractional on strokeRect", () => {
    const buildStroke = (strokeRaster: number, screenFractional: boolean) =>
      new SceneBuilder().build(
        32,
        32,
        (b) => {
          // Stroke center 4.8 with lw=0.4 gives [4.6, 5.0]: integer -> [4,5], coverage -> [5,6], fractional -> AA.
          b.emitStrokeRect(4.8, 4.8, 10, 10, "ff0000", 0.4, screenFractional);
          return 1;
        },
        strokeRaster,
        0,
      );

    const integerRes = executeFlatSceneRgba(buildStroke(0, false));
    const fractionalRes = executeFlatSceneRgba(buildStroke(1, true));
    const coverageRes = executeFlatSceneRgba(buildStroke(2, true));
    try {
      assert.ok(diffPixels(integerRes.rgba, fractionalRes.rgba) > 0);
      assert.ok(diffPixels(integerRes.rgba, coverageRes.rgba) > 0);
      assert.ok(diffPixels(fractionalRes.rgba, coverageRes.rgba) > 0);
    } finally {
      integerRes.release();
      fractionalRes.release();
      coverageRes.release();
    }
  });

  it("caches eligible chartTile by key, invalidates on key/mode change, and enforces nesting depth 32", () => {
    const buildChart = (key: string, color: string, glyphRaster = 0) =>
      new SceneBuilder().build(
        32,
        32,
        (b) => {
          b.emitClipRect(0, 0, 32, 32);
          b.emitClipRect(0, 0, 32, 32);
          b.emitClipRect(4, 4, 16, 16);
          b.emitTransform(1, 0, 0, 1, 0, 0);
          b.emitChartTile(key, (cb) => {
            cb.emitFillRect(4, 4, 16, 16, color);
            return 1;
          });
          b.emitRestore();
          b.emitRestore();
          b.emitRestore();
          b.emitRestore();
          return 9;
        },
        0,
        glyphRaster,
      );

    const cache = new ChartTileCache();
    const first = executeFlatSceneRgba(buildChart("chart-a", "ff0000", 0), {
      chartCache: cache,
    });
    assert.equal(cache.misses, 1);
    assert.equal(cache.hits, 0);
    assert.equal(cache.size, 1);

    // Same key hits cache even with a different body color (proves cached bitmap is blitted).
    const hit = executeFlatSceneRgba(buildChart("chart-a", "00ff00", 0), {
      chartCache: cache,
    });
    assert.equal(cache.hits, 1);
    assert.deepEqual(hit.rgba, first.rgba);

    // Different key misses and stores a new tile.
    const missKey = executeFlatSceneRgba(buildChart("chart-b", "0000ff", 0), {
      chartCache: cache,
    });
    assert.equal(cache.misses, 2);
    assert.equal(cache.size, 2);
    assert.ok(diffPixels(first.rgba, missKey.rgba) > 0);

    // Different glyphRaster mode invalidates cache key.
    const missMode = executeFlatSceneRgba(buildChart("chart-a", "00ff00", 1), {
      chartCache: cache,
    });
    assert.equal(cache.misses, 3);
    assert.equal(cache.size, 3);
    assert.ok(diffPixels(first.rgba, missMode.rgba) > 0);

    first.release();
    hit.release();
    missKey.release();
    missMode.release();
    cache.clear();
    assert.equal(cache.size, 0);

    // Nesting depth > 32 throws limit-exceeded.
    const nestedScene = new SceneBuilder().build(16, 16, (b) => {
      const wrap = (depth: number) => {
        if (depth === 0) {
          b.emitFillRect(0, 0, 4, 4, "000000");
          return 1;
        }
        b.emitChartTile(`k${depth}`, () => wrap(depth - 1));
        return 1;
      };
      return wrap(MAX_CHART_NESTING_DEPTH + 1);
    });
    assert.equal(estimateSceneLayerPeakBytes(nestedScene, 16, 16), 0);
    assert.throws(
      () => executeFlatSceneRgba(nestedScene),
      /Nested chart tile depth exceeds/,
    );
  });

  it("executes all 25 opcodes and all enum variants cleanly", () => {
    const outlines = new Map([["tri", "M 0 0 L 10 0 L 5 10 Z"]]);
    const images = new Map([
      ["img", { width: 1, height: 1, rgba: new Uint8Array([10, 20, 30, 255]) }],
    ]);
    const scene = new SceneBuilder().build(64, 64, (b) => {
      let n = 0;
      const push = (fn: () => void) => {
        fn();
        n++;
      };
      push(() => b.emitFillRect(0, 0, 64, 64, "ffffff")); // 0
      push(() => {
        b.i32(1);
        b.rect(0, 0, 10, 10);
        b.stops([
          [0, "ff0000", 1],
          [1, "0000ff", 1],
        ]);
      }); // 1
      push(() => {
        b.i32(2);
        b.rect(10, 0, 10, 10);
        b.stops([
          [0, "00ff00", 1],
          [1, "000000", 1],
        ]);
        for (const v of [15, 5, 1, 15, 5, 5]) b.num(v);
      }); // 2
      push(() => {
        b.i32(3);
        b.rect(20, 0, 8, 8);
        b.num(8);
        b.bytes([0xaa, 0x55, 0xaa, 0x55, 0xaa, 0x55, 0xaa, 0x55]);
        b.str("ffffff");
        b.str("000000");
        b.bool(false);
      }); // 3
      push(() => b.emitStrokeRect(30, 0, 8, 8, "0000ff", 1)); // 4
      push(() => b.emitGlyphs(2, 20, "000000", 10, 1, [["tri", 0, 0]])); // 5
      for (const sample of [-1, 0, 1]) {
        push(() => {
          b.i32(6);
          b.rect(40 + sample * 2, 0, 4, 4);
          b.str("img");
          b.i32(sample);
          b.bool(false);
          b.bool(false);
        }); // 6
      }
      push(() => {
        b.i32(7);
        b.paintPath(
          [
            { op: "move", pts: [0, 30] },
            { op: "line", pts: [10, 30] },
            { op: "cubic", pts: [12, 32, 14, 34, 16, 36] },
            { op: "close" },
          ],
          "ff0000",
          "000000",
          1,
        );
      }); // 7
      for (let blend = 0; blend <= 6; blend++) {
        push(() => b.emitStyle(blend, 0.8, 0.8)); // 10
      }
      push(() => b.emitTransform(1, 0, 0, 1, 0, 0)); // 8
      push(() => b.emitClipRect(0, 0, 64, 64)); // 9
      push(() => b.emitPixelCenters()); // 11
      push(() => b.emitIntegerScreenGlyphs()); // 12
      push(() => b.emitRestore()); // 13
      push(() => b.emitRestore()); // 13
      push(() => {
        b.i32(15);
        b.bool(false);
        b.bool(false);
        b.path([
          { op: "move", pts: [0, 0] },
          { op: "line", pts: [64, 0] },
          { op: "line", pts: [64, 64] },
          { op: "close" },
        ]);
        b.noShading();
      }); // 15
      push(() => b.emitRestore()); // 13
      push(() =>
        b.emitLayer(0.5, (lb) => {
          lb.emitFillRect(4, 4, 4, 4, "00ff00");
          return 1;
        }),
      ); // 16
      push(() => {
        b.i32(17);
        b.bool(true);
        b.str("000000");
        b.str("");
        b.nested((mb) => {
          mb.emitFillRect(0, 0, 8, 8, "ffffff");
          return 1;
        });
        b.nested((cb) => {
          cb.emitFillRect(0, 0, 8, 8, "ff0000");
          return 1;
        });
      }); // 17
      push(() => {
        b.i32(18);
        b.num(4);
        b.num(4);
        b.i32(2);
        b.i32(2);
        b.matrix(1, 0, 0, 1, 40, 40);
        b.num(1);
        b.num(1);
        b.bool(true);
        b.nested((tb) => {
          tb.emitFillRect(0, 0, 2, 2, "0000ff");
          return 1;
        });
      }); // 18
      push(() =>
        b.emitChartTile("all-ops-chart", (cb) => {
          cb.emitFillRect(20, 20, 4, 4, "112233");
          return 1;
        }),
      ); // 19
      push(() => {
        b.i32(20);
        b.paintPath(
          [
            { op: "move", pts: [0, 40] },
            { op: "line", pts: [8, 40] },
          ],
          "",
          "ff0000",
          2,
        );
        b.path([
          { op: "move", pts: [0, 39] },
          { op: "line", pts: [8, 39] },
          { op: "line", pts: [8, 41] },
          { op: "line", pts: [0, 41] },
          { op: "close" },
        ]);
        b.bool(true);
        for (const v of [0, 39, 8, 41]) b.num(v);
      }); // 20
      push(() => {
        b.i32(21);
        b.paintPath(
          [
            { op: "move", pts: [0, 44] },
            { op: "line", pts: [10, 44] },
          ],
          "",
          "0000ff",
          1,
        );
        b.i32(1);
        b.i32(2);
        b.num(0);
        b.num(44);
        b.num(5);
        b.num(44);
      }); // 21
      push(() => {
        b.i32(22);
        b.paintPath(
          [
            { op: "move", pts: [10, 40] },
            { op: "line", pts: [20, 40] },
            { op: "line", pts: [20, 50] },
            { op: "line", pts: [10, 50] },
            { op: "close" },
          ],
          "",
          "00ff00",
          1,
          "rectangles",
        );
        b.i32(1);
        b.i32(0);
        b.num(10);
        b.num(0);
        b.num(5);
        b.bool(false);
      }); // 22
      push(() => {
        b.i32(23);
        b.paintPath(
          [
            { op: "move", pts: [2, 55] },
            { op: "line", pts: [20, 55] },
          ],
          "",
          "000000",
          1,
        );
      }); // 23
      b.i32(24);
      b.i32(2);
      b.str("img");
      b.i32(0);
      b.bool(false);
      b.num(50);
      b.num(2);
      b.num(2);
      b.num(50);
      b.num(54);
      n += 2; // 24 consumes 2 commands
      push(() => {
        b.i32(25);
        b.rect(0, 0, 64, 64);
      }); // 25
      push(() => b.emitRestore()); // 13
      return n;
    });
    const res = executeFlatSceneRgba(scene, { outlines, images });
    res.release();
  });

  it("rejects malformed negative ODC2 inputs", () => {
    const valid = new SceneBuilder().build(16, 16, (b) => {
      b.emitFillRect(0, 0, 16, 16, "ffffff");
      return 1;
    });

    // Truncated header / stream
    assert.throws(() => executeFlatSceneRgba(valid.subarray(0, 12)));
    assert.throws(() =>
      executeFlatSceneRgba(valid.subarray(0, valid.length - 3)),
    );

    // Unknown opcode (14)
    const unknownOp = new SceneBuilder().build(16, 16, (b) => {
      b.i32(14);
      return 1;
    });
    assert.throws(() => executeFlatSceneRgba(unknownOp));

    // Invalid resource index (missing glyph outline key)
    const missingOutline = new SceneBuilder().build(16, 16, (b) => {
      b.emitGlyphs(0, 0, "000000", 10, 1, [["no-such-glyph", 1, 1]]);
      return 1;
    });
    assert.throws(() => executeFlatSceneRgba(missingOutline));

    // State stack > 128
    const deepStack = new SceneBuilder().build(16, 16, (b) => {
      for (let i = 0; i < 129; i++) b.emitTransform(1, 0, 0, 1, 0, 0);
      for (let i = 0; i < 129; i++) b.emitRestore();
      return 258;
    });
    assert.throws(() => executeFlatSceneRgba(deepStack));

    // Layer depth > 8
    const deepLayer = new SceneBuilder().build(16, 16, (b) => {
      const wrap = (d: number) => {
        if (d === 0) {
          b.emitFillRect(0, 0, 4, 4, "ff0000");
          return 1;
        }
        b.emitLayer(1, () => wrap(d - 1));
        return 1;
      };
      return wrap(9);
    });
    assert.throws(() => executeFlatSceneRgba(deepLayer));

    // Working-set budget overflow
    assert.throws(() =>
      executeFlatSceneRgba(valid, {
        limits: { maxWorkingSetBytes: 64 },
      }),
    );
  });
});
