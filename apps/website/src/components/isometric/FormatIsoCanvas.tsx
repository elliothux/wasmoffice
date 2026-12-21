import { useEffect, useRef } from "react";
import type { FormatId } from "../../i18n/types";
import { createFormatIsoScene, type IsoScene } from "./formatScenes";
import { createPdfScene, createPptxScene } from "./formatScenesSecondary";

interface FormatIsoCanvasProps {
  readonly formatId: FormatId;
  readonly accent: string;
  readonly label: string;
  readonly isHovered: boolean;
  readonly pointerRef: React.MutableRefObject<{ x: number; y: number }>;
}

const VIEWBOX_WIDTH = 420;
const VIEWBOX_HEIGHT = 220;

export function FormatIsoCanvas({
  formatId,
  accent,
  label,
  isHovered,
  pointerRef,
}: FormatIsoCanvasProps) {
  const containerRef = useRef<HTMLDivElement>(null);
  const svgRef = useRef<SVGSVGElement>(null);
  const hoveredRef = useRef<boolean>(isHovered);
  hoveredRef.current = isHovered;

  useEffect(() => {
    const container = containerRef.current;
    const svg = svgRef.current;
    if (!container || !svg) return;

    while (svg.firstChild) {
      svg.removeChild(svg.firstChild);
    }

    const scene: IsoScene = createFormatIsoScene(svg, formatId, accent, {
      createPptxScene,
      createPdfScene,
    });

    const reduceQuery = window.matchMedia("(prefers-reduced-motion: reduce)");
    let pxPerUnit = Math.max(0.5, (container.getBoundingClientRect().width || VIEWBOX_WIDTH) / VIEWBOX_WIDTH);
    let visible = true;
    let rafId = 0;
    let simTime = formatId === "xlsx" ? 0.1 : formatId === "docx" ? 0.8 : formatId === "pptx" ? 1.15 : 0.45;
    let lastNow = 0;
    let hoverMix = hoveredRef.current ? 1 : 0;
    let tiltX = 0;
    let tiltY = 0;

    const drawStatic = (): void => {
      scene.render(1.15, 1 / 60, pxPerUnit, false, 0.25, 0, 0);
    };

    const tick = (now: number): void => {
      rafId = 0;
      if (!visible || reduceQuery.matches) return;

      const dt = lastNow ? Math.min(1 / 24, Math.max(1 / 240, (now - lastNow) / 1000)) : 1 / 60;
      lastNow = now;

      const targetHover = hoveredRef.current ? 1 : 0;
      const hoverFactor = 1 - Math.exp(-dt * 10);
      hoverMix += (targetHover - hoverMix) * hoverFactor;

      const targetX = hoveredRef.current ? pointerRef.current.x : 0;
      const targetY = hoveredRef.current ? pointerRef.current.y : 0;
      const tiltFactor = 1 - Math.exp(-dt * 9);
      tiltX += (targetX - tiltX) * tiltFactor;
      tiltY += (targetY - tiltY) * tiltFactor;

      // Gentle speed boost when user hovers to inspect the 3D layers
      simTime = (simTime + dt * (1 + hoverMix * 0.22)) % scene.loop;
      scene.render(simTime, dt, pxPerUnit, true, hoverMix, tiltX, tiltY);

      rafId = window.requestAnimationFrame(tick);
    };

    const syncLoop = (): void => {
      if (reduceQuery.matches) {
        if (rafId) {
          window.cancelAnimationFrame(rafId);
          rafId = 0;
        }
        drawStatic();
        return;
      }
      if (visible && !rafId) {
        lastNow = 0;
        rafId = window.requestAnimationFrame(tick);
      } else if (!visible && rafId) {
        window.cancelAnimationFrame(rafId);
        rafId = 0;
      }
    };

    const ro = new ResizeObserver(() => {
      const w = container.getBoundingClientRect().width;
      if (w > 0) pxPerUnit = w / VIEWBOX_WIDTH;
      if (reduceQuery.matches) drawStatic();
    });
    ro.observe(container);

    const io = new IntersectionObserver(
      (entries) => {
        visible = entries.some((entry) => entry.isIntersecting);
        syncLoop();
      },
      { threshold: 0.05 },
    );
    io.observe(container);

    const onMotionChange = (): void => {
      syncLoop();
    };
    reduceQuery.addEventListener("change", onMotionChange);

    if (reduceQuery.matches) {
      drawStatic();
    } else {
      syncLoop();
    }

    return () => {
      if (rafId) window.cancelAnimationFrame(rafId);
      ro.disconnect();
      io.disconnect();
      reduceQuery.removeEventListener("change", onMotionChange);
      scene.destroy();
    };
  }, [accent, formatId, pointerRef]);

  return (
    <div ref={containerRef} className="iso-stage relative h-full w-full select-none">
      <svg
        ref={svgRef}
        viewBox={`0 0 ${VIEWBOX_WIDTH} ${VIEWBOX_HEIGHT}`}
        role="img"
        aria-label={label}
        className="block h-full w-full overflow-visible"
        preserveAspectRatio="xMidYMid meet"
      />
    </div>
  );
}
