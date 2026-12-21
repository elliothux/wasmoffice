import { useEffect, useRef } from "react";

interface HalftoneWordmarkProps {
  text?: string;
  variant?: "hero" | "footer";
  className?: string;
}

interface SampledDot {
  x: number;
  y: number;
  alpha: number;
  phase: number;
  nx: number;
  ny: number;
}

function wrapMod(value: number, mod: number): number {
  return ((value % mod) + mod) % mod;
}

export function HalftoneWordmark({
  text = "wasmoffice",
  variant = "footer",
  className = "",
}: HalftoneWordmarkProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const isHero = variant === "hero";

  useEffect(() => {
    const container = containerRef.current;
    const canvas = canvasRef.current;
    if (!container || !canvas) return;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;

    const reducedMotion = window.matchMedia(
      "(prefers-reduced-motion: reduce)",
    ).matches;

    let width = 0;
    let height = 0;
    let dpr = 1;
    let step = isHero ? 6 : 7;
    let dots: SampledDot[] = [];
    let backingCanvas: HTMLCanvasElement | null = null;
    let rafId: number | null = null;
    let visible = false;

    // Shared diagonal beam state for strict mutual exclusion between auto-sweep and hover
    let isHovering = false;
    let hoverMix = 0;
    let targetPointerDiag = 0.5;
    let smoothPointerDiag = 0.5;
    let autoPhaseOffset = 0;
    let lastTimeMs = 1800;

    const sampleWordmark = () => {
      width = container.offsetWidth;
      height = container.offsetHeight;
      if (width === 0 || height === 0) return;

      dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

      step = isHero
        ? width < 640
          ? 4
          : width < 1024
            ? 5
            : 6
        : width < 640
          ? 5
          : width < 1024
            ? 6
            : 7;

      const off = document.createElement("canvas");
      off.width = width;
      off.height = height;
      const octx = off.getContext("2d");
      if (!octx) return;

      const baseSize = 200;
      octx.font = `700 ${baseSize}px "Inter Variable Variable Regular", "Inter", system-ui, -apple-system, sans-serif`;
      const measured = octx.measureText(text).width || baseSize * 5;
      const targetWidth = isHero
        ? Math.min(width * 0.96, 980)
        : Math.min(width * 0.94, 1340);
      const fontSize = Math.min(
        (targetWidth / measured) * baseSize,
        height * (isHero ? 0.94 : 0.9),
      );

      const fontSpec = `700 ${fontSize.toFixed(1)}px "Inter Variable Variable Regular", "Inter", system-ui, -apple-system, sans-serif`;
      const textY = height * (isHero ? 0.52 : 0.56);
      const tracking = `${(-fontSize * 0.035).toFixed(1)}px`;

      octx.clearRect(0, 0, width, height);
      octx.font = fontSpec;
      octx.textAlign = "center";
      octx.textBaseline = "middle";
      octx.fillStyle = "#ffffff";
      if ("letterSpacing" in octx) {
        (octx as CanvasRenderingContext2D & { letterSpacing: string }).letterSpacing = tracking;
      }
      octx.fillText(text, width / 2, textY);

      if (isHero) {
        const back = document.createElement("canvas");
        back.width = Math.round(width * dpr);
        back.height = Math.round(height * dpr);
        const bctx = back.getContext("2d");
        if (bctx) {
          bctx.setTransform(dpr, 0, 0, dpr, 0, 0);
          bctx.font = fontSpec;
          bctx.textAlign = "center";
          bctx.textBaseline = "middle";
          if ("letterSpacing" in bctx) {
            (bctx as CanvasRenderingContext2D & { letterSpacing: string }).letterSpacing = tracking;
          }
          bctx.shadowColor = "rgba(1, 9, 7, 0.72)";
          bctx.shadowBlur = 8;
          bctx.fillStyle = "rgba(1, 9, 7, 0.52)";
          bctx.fillText(text, width / 2, textY);
          backingCanvas = back;
        }
      } else {
        backingCanvas = null;
      }

      const pixels = octx.getImageData(0, 0, width, height).data;
      const nextDots: SampledDot[] = [];

      for (let y = step / 2; y < height; y += step) {
        for (let x = step / 2; x < width; x += step) {
          const px = Math.min(width - 1, Math.floor(x));
          const py = Math.min(height - 1, Math.floor(y));
          const idx = (py * width + px) * 4 + 3;
          const a = (pixels[idx] ?? 0) / 255;
          if (a > 0.08) {
            nextDots.push({
              x,
              y,
              alpha: a,
              phase: Math.sin(x * 0.067 + y * 0.091) * 6.283,
              nx: x / width,
              ny: y / height,
            });
          } else if (!isHero) {
            const edgeFade =
              Math.sin((x / width) * Math.PI) *
              Math.sin((y / height) * Math.PI);
            if (
              edgeFade > 0.16 &&
              (Math.floor(x / step) + Math.floor(y / step)) % 2 === 0
            ) {
              nextDots.push({
                x,
                y,
                alpha: 0.045 * edgeFade,
                phase: Math.cos(x * 0.04 - y * 0.07) * 6.283,
                nx: x / width,
                ny: y / height,
              });
            }
          }
        }
      }
      dots = nextDots;
    };

    const drawFrame = (timeMs: number) => {
      if (width === 0 || height === 0) return;
      lastTimeMs = timeMs;
      ctx.clearRect(0, 0, width, height);

      if (backingCanvas) {
        ctx.drawImage(backingCanvas, 0, 0, width, height);
      }

      // Smoothly transition between mutually exclusive auto-sweep (0) and hover beam (1)
      const mixTarget = isHovering ? 1 : 0;
      const mixRate = reducedMotion ? 1 : isHovering ? 0.22 : 0.14;
      hoverMix += (mixTarget - hoverMix) * mixRate;
      if (Math.abs(mixTarget - hoverMix) < 0.008) hoverMix = mixTarget;
      smoothPointerDiag += (targetPointerDiag - smoothPointerDiag) * (reducedMotion ? 1 : 0.24);

      const autoWeight = 1 - hoverMix;
      const hoverWeight = hoverMix;

      const t = timeMs * 0.001;
      const maxRadius = step * (isHero ? 0.42 : 0.44);

      // Unified Hero optical beam parameters (identical shape for auto-sweep and hover)
      const hAutoBeamA = wrapMod(t * 0.34 + autoPhaseOffset, 1.6) - 0.3;
      const hAutoBeamB = wrapMod(t * 0.21 + 0.8 + autoPhaseOffset, 1.6) - 0.3;

      // Footer beam parameters
      const fAutoBeamA = wrapMod(t * 0.22 + autoPhaseOffset, 1.8) - 0.4;
      const fAutoBeamB = wrapMod(t * 0.14 + 0.9 + autoPhaseOffset, 1.8) - 0.4;

      for (let i = 0; i < dots.length; i += 1) {
        const d = dots[i]!;
        const isGlyph = d.alpha > 0.08;
        const diag = d.nx * 0.85 + d.ny * 0.25;

        if (isHero) {
          // Evaluate exact same optical beam profile for auto and hover, strictly mutually exclusive
          let autoBand = 0;
          let autoLead = 0;
          if (autoWeight > 0.001) {
            const aSweepA = Math.max(
              0,
              1 - Math.abs(diag - (hAutoBeamA - 0.08)) / 0.13,
            );
            const aSweepB = Math.max(
              0,
              1 - Math.abs(diag - (hAutoBeamB - 0.08)) / 0.16,
            );
            autoBand = Math.min(1, aSweepA * 1.15 + aSweepB * 0.45);
            autoLead = Math.max(0, 1 - Math.abs(diag - hAutoBeamA) / 0.045);
          }

          let hoverBand = 0;
          let hoverLead = 0;
          if (hoverWeight > 0.001) {
            const hSweep = Math.max(
              0,
              1 - Math.abs(diag - (smoothPointerDiag - 0.08)) / 0.13,
            );
            hoverBand = Math.min(1, hSweep * 1.15);
            hoverLead = Math.max(
              0,
              1 - Math.abs(diag - smoothPointerDiag) / 0.045,
            );
          }

          const beam = Math.min(1, autoBand * autoWeight + hoverBand * hoverWeight);
          const lead = Math.min(1, autoLead * autoWeight + hoverLead * hoverWeight);

          let r = Math.round(24 + (2 - 24) * beam);
          let g = Math.round(255 + (148 - 255) * beam);
          let b = Math.round(174 + (98 - 174) * beam);
          let radiusFactor = 0.8 - beam * 0.2;
          let alphaBase = 0.94 - beam * 0.12;

          if (lead > 0) {
            r = Math.round(r + (218 - r) * lead);
            g = Math.round(g + (255 - g) * lead);
            b = Math.round(b + (240 - b) * lead);
            radiusFactor = radiusFactor + (0.96 - radiusFactor) * lead;
            alphaBase = Math.max(alphaBase, 0.94 + lead * 0.06);
          }

          const radius = maxRadius * radiusFactor * Math.min(1, d.alpha * 1.15);
          const fillAlpha = Math.min(1, alphaBase * d.alpha);
          ctx.fillStyle = `rgba(${r}, ${g}, ${b}, ${fillAlpha.toFixed(3)})`;
          ctx.beginPath();
          ctx.arc(d.x, d.y, radius, 0, Math.PI * 2);
          ctx.fill();
          continue;
        }

        const autoSweepA =
          autoWeight > 0.001
            ? Math.max(0, 1 - Math.abs(diag - fAutoBeamA) / 0.18) * autoWeight
            : 0;
        const autoSweepB =
          autoWeight > 0.001
            ? Math.max(0, 1 - Math.abs(diag - fAutoBeamB) / 0.24) * 0.55 * autoWeight
            : 0;
        const hoverSweep =
          hoverWeight > 0.001
            ? Math.max(0, 1 - Math.abs(diag - smoothPointerDiag) / 0.18) * hoverWeight
            : 0;
        const shimmer =
          0.5 + 0.5 * Math.sin(t * 1.9 + d.phase + d.nx * 7.0 - d.ny * 3.0);

        if (!isGlyph) {
          const ambAlpha = Math.min(
            0.35,
            d.alpha * (0.7 + shimmer * 0.6) + (autoSweepA + hoverSweep) * 0.09,
          );
          if (ambAlpha < 0.015) continue;
          ctx.fillStyle = `rgba(9, 188, 138, ${ambAlpha.toFixed(3)})`;
          ctx.beginPath();
          ctx.arc(d.x, d.y, step * 0.16, 0, Math.PI * 2);
          ctx.fill();
          continue;
        }

        const energy = Math.min(
          1,
          0.18 + shimmer * 0.26 + (autoSweepA + hoverSweep) * 0.72 + autoSweepB * 0.38,
        );
        const radius =
          maxRadius * (0.52 + energy * 0.52) * Math.min(1, d.alpha * 1.15);

        let r = 9;
        let g = 188;
        let b = 138;
        if (energy < 0.52) {
          const k = energy / 0.52;
          r = Math.round(9 + (105 - 9) * k);
          g = Math.round(188 + (236 - 188) * k);
          b = Math.round(138 + (191 - 138) * k);
        } else {
          const k = (energy - 0.52) / 0.48;
          r = Math.round(105 + (242 - 105) * k);
          g = Math.round(236 + (255 - 236) * k);
          b = Math.round(191 + (250 - 191) * k);
        }

        const fillAlpha = Math.min(1, (0.28 + energy * 0.58) * d.alpha);
        ctx.fillStyle = `rgba(${r}, ${g}, ${b}, ${fillAlpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(d.x, d.y, radius, 0, Math.PI * 2);
        ctx.fill();
      }
    };

    const startLoop = () => {
      if (reducedMotion || rafId !== null || !visible) return;
      const tick = (now: number) => {
        drawFrame(now);
        rafId = window.requestAnimationFrame(tick);
      };
      rafId = window.requestAnimationFrame(tick);
    };

    const stopLoop = () => {
      if (rafId !== null) {
        window.cancelAnimationFrame(rafId);
        rafId = null;
      }
    };

    const updatePointerDiag = (e: PointerEvent) => {
      const rect = container.getBoundingClientRect();
      if (rect.width === 0 || rect.height === 0) return;
      const nx = Math.max(0, Math.min(1, (e.clientX - rect.left) / rect.width));
      const ny = Math.max(0, Math.min(1, (e.clientY - rect.top) / rect.height));
      targetPointerDiag = nx * 0.85 + ny * 0.25;
      if (hoverMix < 0.05) {
        smoothPointerDiag = targetPointerDiag;
      }
    };

    const onPointerEnter = (e: PointerEvent) => {
      updatePointerDiag(e);
      isHovering = true;
      if (reducedMotion) drawFrame(lastTimeMs);
    };

    const onPointerMove = (e: PointerEvent) => {
      updatePointerDiag(e);
      isHovering = true;
      if (reducedMotion) drawFrame(lastTimeMs);
    };

    const onPointerLeave = () => {
      // Hand off auto-sweep seamlessly from the cursor's exit diagonal with zero jump
      const clampedDiag = Math.max(-0.3, Math.min(1.3, smoothPointerDiag));
      const desiredMod = wrapMod(clampedDiag + 0.3, isHero ? 1.6 : 1.8);
      const speed = isHero ? 0.34 : 0.22;
      const period = isHero ? 1.6 : 1.8;
      autoPhaseOffset = desiredMod - wrapMod(lastTimeMs * 0.001 * speed, period);
      isHovering = false;
      if (reducedMotion) drawFrame(lastTimeMs);
    };

    sampleWordmark();
    drawFrame(1800);

    void document.fonts?.ready.then(() => {
      sampleWordmark();
      drawFrame(lastTimeMs);
    });

    const resizeObs = new ResizeObserver(() => {
      sampleWordmark();
      drawFrame(performance.now());
    });
    resizeObs.observe(container);

    const io = new IntersectionObserver(
      (entries) => {
        visible = entries.some((entry) => entry.isIntersecting);
        if (visible) startLoop();
        else stopLoop();
      },
      { threshold: 0.05 },
    );
    io.observe(container);

    container.addEventListener("pointerenter", onPointerEnter);
    container.addEventListener("pointermove", onPointerMove);
    container.addEventListener("pointerleave", onPointerLeave);

    return () => {
      stopLoop();
      resizeObs.disconnect();
      io.disconnect();
      container.removeEventListener("pointerenter", onPointerEnter);
      container.removeEventListener("pointermove", onPointerMove);
      container.removeEventListener("pointerleave", onPointerLeave);
    };
  }, [isHero, text]);

  return (
    <div
      ref={containerRef}
      aria-label={text}
      className={`relative w-full select-none overflow-hidden ${
        isHero
          ? "h-[84px] min-[640px]:h-[118px] min-[1024px]:h-[144px] min-[1440px]:h-[158px]"
          : "h-[160px] min-[640px]:h-[240px] min-[1024px]:h-[320px] min-[1440px]:h-[360px]"
      } ${className}`}
    >
      <canvas
        ref={canvasRef}
        className="block h-full w-full"
        style={{
          maskImage: isHero
            ? undefined
            : "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 18%, #000 78%, rgba(0,0,0,0) 100%)",
          WebkitMaskImage: isHero
            ? undefined
            : "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 18%, #000 78%, rgba(0,0,0,0) 100%)",
        }}
      />
      {!isHero ? (
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-x-0 bottom-0 h-24"
          style={{
            background:
              "linear-gradient(180deg, rgba(1, 9, 7, 0) 0%, #010907 100%)",
          }}
        />
      ) : null}
    </div>
  );
}
