import { useEffect, useRef } from "react";

interface EmeraldArcCanvasProps {
  className?: string;
}

interface ArcDot {
  x: number;
  y: number;
  nx: number;
  distFactor: number;
  phase: number;
}

export function EmeraldArcCanvas({ className = "" }: EmeraldArcCanvasProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);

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
    let step = 6;
    let dots: ArcDot[] = [];
    let rafId: number | null = null;
    let visible = false;

    const buildDots = () => {
      width = container.offsetWidth;
      height = container.offsetHeight;
      if (width === 0 || height === 0) return;

      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

      step = width < 640 ? 5 : 6;
      const next: ArcDot[] = [];
      const bandWidth = Math.max(58, height * 0.24);
      const innerFade = Math.max(24, height * 0.14);

      for (let y = step / 2; y < height; y += step) {
        for (let x = step / 2; x < width; x += step) {
          const nx = x / width;
          const u = (nx - 0.5) * 2; // -1..1
          // Inverted parabolic bowl with generous top headroom so no edge clips
          const arcY = height * (0.26 + 0.6 * (1 - u * u));
          const dy = y - arcY;

          // Asymmetric falloff: soft upward halo inside the bowl, crisp drop below the rim
          const dist = dy < 0 ? Math.abs(dy) / bandWidth : dy / innerFade;
          if (dist > 1.7) continue;

          const baseIntensity = Math.exp(-dist * dist * 1.45);
          // Fade out gracefully at side, top, and bottom edges
          const sideFade = Math.max(0, 1 - Math.pow(Math.abs(u), 1.9));
          const topFade = Math.min(1, y / Math.max(1, height * 0.28));
          const bottomFade = Math.min(1, (height - y) / Math.max(1, height * 0.08));
          const factor = baseIntensity * sideFade * topFade * bottomFade;
          if (factor < 0.03) continue;

          next.push({
            x,
            y,
            nx,
            distFactor: factor,
            phase: Math.sin(x * 0.043 + y * 0.059) * 6.283,
          });
        }
      }
      dots = next;
    };

    const drawFrame = (timeMs: number) => {
      if (width === 0 || height === 0) return;
      ctx.clearRect(0, 0, width, height);

      const t = timeMs * 0.001;
      // Two counter-sweeping luminous energy waves gliding along the emerald arc
      const waveA = 0.5 + Math.sin(t * 0.55) * 0.42;
      const waveB = ((t * 0.14) % 1.4) - 0.2;
      const maxR = step * 0.34;

      for (let i = 0; i < dots.length; i += 1) {
        const d = dots[i]!;
        const glowA = Math.exp(-(((d.nx - waveA) / 0.22) ** 2));
        const glowB = Math.exp(-(((d.nx - waveB) / 0.14) ** 2));
        const shimmer = 0.78 + 0.22 * Math.sin(t * 2.1 + d.phase + d.nx * 5.0);

        const energy = Math.min(
          1,
          d.distFactor * shimmer * (0.62 + glowA * 0.46 + glowB * 0.35),
        );
        if (energy < 0.025) continue;

        let r = 9;
        let g = 188;
        let b = 138;
        if (energy > 0.52) {
          const k = (energy - 0.52) / 0.48;
          r = Math.round(9 + (116 - 9) * k);
          g = Math.round(188 + (244 - 188) * k);
          b = Math.round(138 + (202 - 138) * k);
        }

        ctx.fillStyle = `rgba(${r}, ${g}, ${b}, ${(energy * 0.92).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(d.x, d.y, maxR * (0.48 + energy * 0.52), 0, Math.PI * 2);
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

    buildDots();
    drawFrame(1400);

    const ro = new ResizeObserver(() => {
      buildDots();
      drawFrame(performance.now());
    });
    ro.observe(container);

    const io = new IntersectionObserver(
      (entries) => {
        visible = entries.some((entry) => entry.isIntersecting);
        if (visible) startLoop();
        else stopLoop();
      },
      { threshold: 0.04 },
    );
    io.observe(container);

    return () => {
      stopLoop();
      ro.disconnect();
      io.disconnect();
    };
  }, []);

  return (
    <div
      ref={containerRef}
      aria-hidden="true"
      className={`pointer-events-none relative h-full w-full overflow-hidden ${className}`}
    >
      <canvas ref={canvasRef} className="block h-full w-full" />
    </div>
  );
}
