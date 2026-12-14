export type Canvas2D =
  CanvasRenderingContext2D | OffscreenCanvasRenderingContext2D;

let coarseCoverage: boolean | undefined;

export function hasCoarseCanvasCoverage(): boolean {
  if (coarseCoverage !== undefined) return coarseCoverage;
  const canvas = new OffscreenCanvas(20, 20);
  const sample = canvas.getContext("2d");
  if (!sample) return (coarseCoverage = false);
  // A curved outline distinguishes quantized multisampling from analytic coverage.
  sample.fill(
    new Path2D("M 1.25 12.5 Q 2.5 1.25 12 1.75 C 19 3 17 16.25 7.5 18 Z"),
  );
  const pixels = sample.getImageData(0, 0, 20, 20).data;
  const levels = new Set<number>();
  for (let i = 3; i < pixels.length && levels.size < 8; i += 4) {
    const alpha = pixels[i]!;
    if (alpha > 0 && alpha < 255) levels.add(alpha);
  }
  canvas.width = canvas.height = 0;
  coarseCoverage = levels.size > 0 && levels.size < 8;
  return coarseCoverage;
}
