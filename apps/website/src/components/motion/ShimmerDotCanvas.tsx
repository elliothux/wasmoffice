import { useEffect, useMemo, useRef, useState } from "react";

const PERM: number[] = Array.from({ length: 512 });
for (let i = 0; i < 256; i += 1) {
  const val = Math.floor(
    (((Math.sin(i * 127.1 + 311.7) * 43758.5453) % 1) + 1) % 1 * 256,
  );
  PERM[i] = val;
  PERM[i + 256] = val;
}

function fade(t: number): number {
  return t * t * t * (t * (t * 6 - 15) + 10);
}

function lerp(t: number, a: number, b: number): number {
  return a + t * (b - a);
}

function grad(hash: number, x: number, y: number): number {
  const h = hash & 15;
  const u = h < 8 ? x : y;
  const v = h < 4 ? y : h === 12 || h === 14 ? x : 0;
  return (h & 1 ? -u : u) + (h & 2 ? -v : v);
}

function perlin2d(x: number, y: number): number {
  const X = Math.floor(x) & 255;
  const Y = Math.floor(y) & 255;
  const xf = x - Math.floor(x);
  const yf = y - Math.floor(y);
  const u = fade(xf);
  const v = fade(yf);
  const pX = PERM[X] ?? 0;
  const pX1 = PERM[X + 1] ?? 0;
  const aa = (pX + Y) & 511;
  const ab = (pX + Y + 1) & 511;
  const ba = (pX1 + Y) & 511;
  const bb = (pX1 + Y + 1) & 511;
  return lerp(
    v,
    lerp(u, grad(PERM[aa] ?? 0, xf, yf), grad(PERM[ba] ?? 0, xf - 1, yf)),
    lerp(
      u,
      grad(PERM[ab] ?? 0, xf, yf - 1),
      grad(PERM[bb] ?? 0, xf - 1, yf - 1),
    ),
  );
}

function buildMaskDataUrl(width: number, height: number, scale: number): string {
  const w = Math.max(16, Math.round(width));
  const h = Math.max(16, Math.round(height));
  const tile = document.createElement("canvas");
  tile.width = w;
  tile.height = h;
  const ctx = tile.getContext("2d");
  if (!ctx) return "";

  const img = ctx.createImageData(w, h);
  const data = img.data;
  for (let y = 0; y < h; y += 1) {
    for (let x = 0; x < w; x += 1) {
      const value = ((perlin2d(x / scale, y / scale) + 1) / 2) * 255;
      const idx = (x + y * w) * 4;
      data[idx] = value;
      data[idx + 1] = value;
      data[idx + 2] = value;
      data[idx + 3] = 255;
    }
  }
  ctx.putImageData(img, 0, 0);

  const mirrored = document.createElement("canvas");
  mirrored.width = w * 4;
  mirrored.height = h;
  const mctx = mirrored.getContext("2d");
  if (!mctx) return tile.toDataURL();

  mctx.drawImage(tile, 0, 0);
  mctx.save();
  mctx.translate(w * 2, 0);
  mctx.scale(-1, 1);
  mctx.drawImage(tile, 0, 0);
  mctx.restore();
  mctx.drawImage(tile, w * 2, 0);
  mctx.save();
  mctx.translate(w * 4, 0);
  mctx.scale(-1, 1);
  mctx.drawImage(tile, 0, 0);
  mctx.restore();

  return mirrored.toDataURL();
}

function toRgbColor(color: string): string {
  const trimmed = color.trim();
  if (trimmed.startsWith("rgb(")) return trimmed;
  const hex = trimmed.replace(/^#/, "");
  if (hex.length === 6) {
    const r = Number.parseInt(hex.slice(0, 2), 16);
    const g = Number.parseInt(hex.slice(2, 4), 16);
    const b = Number.parseInt(hex.slice(4, 6), 16);
    if (!Number.isNaN(r) && !Number.isNaN(g) && !Number.isNaN(b)) {
      return `rgb(${r}, ${g}, ${b})`;
    }
  }
  return "rgb(105, 236, 191)";
}

interface ShimmerDotCanvasProps {
  color?: string;
  size?: number;
  gap?: number;
  speed?: number;
  reverse?: boolean;
  className?: string;
}

export function ShimmerDotCanvas({
  color = "rgb(9, 188, 138)",
  size = 2,
  gap = 4,
  speed = 30,
  reverse = false,
  className = "",
}: ShimmerDotCanvasProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [dims, setDims] = useState({ width: 0, height: 0 });
  const [reduceMotion, setReduceMotion] = useState(false);

  const maskUrl = useMemo(() => {
    if (dims.width === 0 || dims.height === 0) return "";
    return buildMaskDataUrl(dims.width, dims.height, Math.max(25, size * 2));
  }, [dims.height, dims.width, size]);

  const durationMs = useMemo(() => {
    if (dims.width === 0) return 38513;
    return Math.round((dims.width * 2250) / speed);
  }, [dims.width, speed]);

  useEffect(() => {
    const mq = window.matchMedia("(prefers-reduced-motion: reduce)");
    setReduceMotion(mq.matches);
    const onChange = (event: MediaQueryListEvent): void => {
      setReduceMotion(event.matches);
    };
    mq.addEventListener("change", onChange);
    return () => mq.removeEventListener("change", onChange);
  }, []);

  useEffect(() => {
    const container = containerRef.current;
    const canvas = canvasRef.current;
    if (!container || !canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const draw = () => {
      const w = container.offsetWidth;
      const h = container.offsetHeight;
      if (w === 0 || h === 0) return;
      canvas.width = w;
      canvas.height = h;
      ctx.clearRect(0, 0, w, h);

      const step = size + gap;
      const normalized = toRgbColor(color);
      for (let y = 0; y < h; y += step) {
        for (let x = 0; x < w; x += step) {
          const alpha = 0.25 + Math.random() * 0.75;
          ctx.fillStyle = normalized.replace(")", `, ${alpha.toFixed(3)})`);
          ctx.fillRect(x, y, size, size);
        }
      }
    };

    const observer = new ResizeObserver((entries) => {
      for (const entry of entries) {
        const { width, height } = entry.contentRect;
        setDims({ width: Math.round(width), height: Math.round(height) });
      }
      draw();
    });

    observer.observe(container);
    draw();
    return () => observer.disconnect();
  }, [color, gap, size]);

  return (
    <div
      ref={containerRef}
      className={`pointer-events-none overflow-hidden ${className}`}
      aria-hidden="true"
    >
      <canvas
        ref={canvasRef}
        style={{
          width: "100%",
          height: "100%",
          display: "block",
          maskImage: maskUrl ? `url(${maskUrl})` : undefined,
          WebkitMaskImage: maskUrl ? `url(${maskUrl})` : undefined,
          maskMode: "luminance",
          maskSize: "300% 100%",
          WebkitMaskSize: "300% 100%",
          maskRepeat: "repeat-x",
          WebkitMaskRepeat: "repeat-x",
          animation:
            maskUrl && !reduceMotion
              ? `moveShimmerMask ${durationMs}ms linear infinite`
              : undefined,
          animationDirection: reverse ? "reverse" : "normal",
          willChange: "mask-position",
        }}
      />
    </div>
  );
}
