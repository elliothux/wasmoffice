import { useEffect, useRef } from "react";
import { ChevronRightIcon } from "../icons";

interface OrbitStop {
  cx: number;
  cy: number;
  glowRx: number;
  glowRy: number;
  strokeRx: number;
  strokeRy: number;
}

const ORBIT_STOPS: readonly OrbitStop[] = [
  { cx: 50, cy: 0, glowRx: 25, glowRy: 50, strokeRx: 20.7, strokeRy: 50 },
  { cx: 100, cy: 50, glowRx: 25, glowRy: 35.4, strokeRx: 16.2, strokeRy: 41.2 },
  { cx: 50, cy: 100, glowRx: 25, glowRy: 50, strokeRx: 20.7, strokeRy: 50 },
  { cx: 0, cy: 50, glowRx: 25, glowRy: 34.4, strokeRx: 16.6, strokeRy: 43.1 },
];

const HOVER_TARGET: OrbitStop = {
  cx: 50,
  cy: 50,
  glowRx: 50,
  glowRy: 100,
  strokeRx: 75,
  strokeRy: 181.16,
};

const SEGMENT_DURATION_MS = 800;
const CYCLE_DURATION_MS = SEGMENT_DURATION_MS * ORBIT_STOPS.length;

function lerp(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

function sampleOrbit(phaseMs: number): OrbitStop {
  const normalized =
    ((phaseMs % CYCLE_DURATION_MS) + CYCLE_DURATION_MS) % CYCLE_DURATION_MS;
  const scaled = (normalized / CYCLE_DURATION_MS) * ORBIT_STOPS.length;
  const idxA = Math.floor(scaled) % ORBIT_STOPS.length;
  const idxB = (idxA + 1) % ORBIT_STOPS.length;
  const t = scaled - Math.floor(scaled);
  const a = ORBIT_STOPS[idxA] ?? ORBIT_STOPS[0]!;
  const b = ORBIT_STOPS[idxB] ?? ORBIT_STOPS[0]!;
  return {
    cx: lerp(a.cx, b.cx, t),
    cy: lerp(a.cy, b.cy, t),
    glowRx: lerp(a.glowRx, b.glowRx, t),
    glowRy: lerp(a.glowRy, b.glowRy, t),
    strokeRx: lerp(a.strokeRx, b.strokeRx, t),
    strokeRy: lerp(a.strokeRy, b.strokeRy, t),
  };
}

interface OrbitGlowButtonProps {
  label: string;
  href: string;
  className?: string;
}

export function OrbitGlowButton({
  label,
  href,
  className = "",
}: OrbitGlowButtonProps) {
  const glowRef = useRef<HTMLSpanElement>(null);
  const strokeRef = useRef<HTMLSpanElement>(null);
  const hoveredRef = useRef(false);

  useEffect(() => {
    const glow = glowRef.current;
    const stroke = strokeRef.current;
    if (!glow || !stroke) return;

    const apply = (state: OrbitStop, glowOpacity: number) => {
      glow.style.background = `radial-gradient(${state.glowRx.toFixed(2)}% ${state.glowRy.toFixed(2)}% at ${state.cx.toFixed(2)}% ${state.cy.toFixed(2)}%, rgb(105, 236, 191) 0%, rgba(105, 236, 191, 0) 100%)`;
      glow.style.opacity = glowOpacity.toFixed(3);
      stroke.style.background = `radial-gradient(${state.strokeRx.toFixed(2)}% ${state.strokeRy.toFixed(2)}% at ${state.cx.toFixed(2)}% ${state.cy.toFixed(2)}%, rgb(105, 236, 191) 0%, rgba(105, 236, 191, 0) 100%)`;
    };

    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      apply(ORBIT_STOPS[0]!, 0.72);
      return;
    }

    let rafId = 0;
    let lastTime = performance.now();
    let phaseMs = 0;
    let hoverBlend = 0;

    const tick = (now: number) => {
      const dt = Math.min(now - lastTime, 64);
      lastTime = now;
      const target = hoveredRef.current ? 1 : 0;
      hoverBlend =
        hoverBlend < target
          ? Math.min(1, hoverBlend + dt / 280)
          : Math.max(0, hoverBlend - dt / 280);
      if (hoverBlend < 1) {
        phaseMs = (phaseMs + dt) % CYCLE_DURATION_MS;
      }
      const orbit = sampleOrbit(phaseMs);
      apply(
        {
          cx: lerp(orbit.cx, HOVER_TARGET.cx, hoverBlend),
          cy: lerp(orbit.cy, HOVER_TARGET.cy, hoverBlend),
          glowRx: lerp(orbit.glowRx, HOVER_TARGET.glowRx, hoverBlend),
          glowRy: lerp(orbit.glowRy, HOVER_TARGET.glowRy, hoverBlend),
          strokeRx: lerp(orbit.strokeRx, HOVER_TARGET.strokeRx, hoverBlend),
          strokeRy: lerp(orbit.strokeRy, HOVER_TARGET.strokeRy, hoverBlend),
        },
        lerp(0.85, 1, hoverBlend),
      );
      rafId = window.requestAnimationFrame(tick);
    };

    rafId = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(rafId);
  }, []);

  return (
    <a
      href={href}
      onMouseEnter={() => {
        hoveredRef.current = true;
      }}
      onMouseLeave={() => {
        hoveredRef.current = false;
      }}
      className={`group relative inline-flex h-[44px] items-center justify-center gap-[8px] overflow-hidden rounded-[118px] px-[22px] pr-[16px] py-[10px] select-none ${className}`}
    >
      <span
        ref={glowRef}
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 z-0 rounded-[72px]"
        style={{
          filter: "blur(15px)",
          WebkitFilter: "blur(15px)",
          background:
            "radial-gradient(25% 50% at 50% 0%, rgb(105, 236, 191) 0%, rgba(105, 236, 191, 0) 100%)",
        }}
      />
      <span
        ref={strokeRef}
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 z-0 rounded-[72px]"
        style={{
          background:
            "radial-gradient(20.7% 50% at 50% 0%, rgb(105, 236, 191) 0%, rgba(105, 236, 191, 0) 100%)",
        }}
      />
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-[2px] z-[1] rounded-[114px] bg-[#010907]"
      />
      <span
        aria-hidden="true"
        className="pointer-events-none absolute inset-[2px] z-[2] rounded-[114px] bg-[#cffce70a]"
        style={{
          backdropFilter: "blur(6px)",
          WebkitBackdropFilter: "blur(6px)",
          boxShadow:
            "inset 0px 12px 32px 0px rgba(105, 236, 191, 0.04), inset 0px 0px 20px 0px rgba(9, 188, 138, 0.12), inset 0px 0px 12px 0px rgba(105, 236, 191, 0.08), inset 0px 0px 8px 0px rgba(105, 236, 191, 0.04), inset 0px 1px 1px 0px rgba(105, 236, 191, 0.16)",
        }}
      />
      <span className="relative z-10 text-[14px] leading-[20px] font-medium text-[#f4f7f5f5]">
        {label}
      </span>
      <ChevronRightIcon className="relative z-10 h-4 w-4 text-[#f4f7f5] transition-transform duration-300 group-hover:translate-x-0.5" />
    </a>
  );
}
