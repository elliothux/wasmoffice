import { useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { messages } from "@wasmoffice/ui/messages";
import type { UiSnapshot } from "./context.js";

export function PptxSlideRail({
  locale,
  children,
}: {
  locale: UiSnapshot["locale"];
  children: ReactNode;
}) {
  const rail = useRef<HTMLDivElement>(null);
  const drag = useRef<{ id: number; x: number; width: number } | null>(null);
  const [bounds, setBounds] = useState<{
    initial: number;
    min: number;
    max: number;
  }>();
  const [preferred, setPreferred] = useState<number>();

  useLayoutEffect(() => {
    const element = rail.current;
    const workbench = element?.parentElement;
    if (!element || !workbench) return;
    const style = getComputedStyle(element);
    const token = (name: string) =>
      Number.parseFloat(
        style.getPropertyValue("--wasmoffice-pptx-rail-" + name),
      );
    const initial = token("default");
    const minimum = token("min");
    const maximum = token("max");
    const share = token("share") / 100;
    if (![initial, minimum, maximum, share].every(Number.isFinite)) return;
    const resize = () => {
      const max = Math.min(maximum, Math.floor(workbench.clientWidth * share));
      setBounds((previous) =>
        previous?.max === max
          ? previous
          : { initial, min: Math.min(minimum, max), max },
      );
    };
    resize();
    const observer = new ResizeObserver(resize);
    observer.observe(workbench);
    return () => observer.disconnect();
  }, []);

  const clamp = (width: number) =>
    bounds ? Math.min(bounds.max, Math.max(bounds.min, width)) : width;
  const width = bounds ? clamp(preferred ?? bounds.initial) : undefined;

  return (
    <div className="wasmoffice-pptx-slide-rail" ref={rail} style={{ width }}>
      {children}
      <div
        className="wasmoffice-pptx-slide-divider"
        role="separator"
        tabIndex={0}
        aria-label={messages(locale).pptxResizeSlideThumbnails}
        aria-orientation="vertical"
        aria-valuemin={bounds?.min}
        aria-valuemax={bounds?.max}
        aria-valuenow={width}
        onKeyDown={(event) => {
          if (!bounds || width === undefined) return;
          const { key } = event;
          const step =
            key === "ArrowLeft" ? -16 : key === "ArrowRight" ? 16 : 0;
          if (!step && key !== "Home" && key !== "End") return;
          event.preventDefault();
          setPreferred((previous) =>
            step
              ? clamp(clamp(previous ?? bounds.initial) + step)
              : key === "Home"
                ? bounds.min
                : bounds.max,
          );
        }}
        onPointerDown={(event) => {
          if (!event.isPrimary || event.button !== 0 || width === undefined)
            return;
          event.preventDefault();
          event.currentTarget.focus({ preventScroll: true });
          event.currentTarget.setPointerCapture(event.pointerId);
          drag.current = { id: event.pointerId, x: event.clientX, width };
        }}
        onPointerMove={(event) => {
          const start = drag.current;
          if (start?.id === event.pointerId)
            setPreferred(
              clamp(start.width + Math.round(event.clientX - start.x)),
            );
        }}
        onLostPointerCapture={(event) => {
          if (drag.current?.id === event.pointerId) drag.current = null;
        }}
      />
    </div>
  );
}
