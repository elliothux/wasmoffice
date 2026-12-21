import { useEffect, useRef, useState, type ReactNode } from "react";

interface FadeInProps {
  children: ReactNode;
  className?: string;
  delay?: number;
  offsetY?: number;
}

export function FadeIn({
  children,
  className = "",
  delay = 0,
  offsetY = 28,
}: FadeInProps) {
  const ref = useRef<HTMLDivElement>(null);
  const [visible, setVisible] = useState(false);

  useEffect(() => {
    const node = ref.current;
    if (!node) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setVisible(true);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting) {
            setVisible(true);
            observer.disconnect();
          }
        }
      },
      { threshold: 0.01, rootMargin: "0px 0px 80px 0px" },
    );
    observer.observe(node);
    return () => observer.disconnect();
  }, []);

  return (
    <div
      ref={ref}
      className={className}
      style={{
        opacity: visible ? 1 : 0,
        transform: visible ? "translateY(0px)" : `translateY(${offsetY}px)`,
        transition: `opacity 0.6s cubic-bezier(0.22, 1, 0.36, 1) ${delay}s, transform 0.7s cubic-bezier(0.22, 1, 0.36, 1) ${delay}s`,
      }}
    >
      {children}
    </div>
  );
}

interface SpringAppearProps {
  children: ReactNode;
  delay?: number;
  fromY?: number;
  stiffness?: number;
  damping?: number;
  mass?: number;
  className?: string;
}

export function SpringAppear({
  children,
  delay = 0,
  fromY = 52,
  stiffness = 40,
  damping = 30,
  mass = 1,
  className = "",
}: SpringAppearProps) {
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const node = ref.current;
    if (!node) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      node.style.opacity = "1";
      node.style.transform = "none";
      return;
    }

    node.style.opacity = "0.001";
    node.style.transform = `translate3d(0, ${fromY}px, 0)`;

    let rafId = 0;
    let position = fromY;
    let velocity = 0;
    let lastTime = 0;

    const timeoutId = window.setTimeout(() => {
      lastTime = performance.now();
      const step = (now: number) => {
        const dt = Math.min((now - lastTime) / 1000, 0.032);
        lastTime = now;
        const h = dt / 2;
        for (let i = 0; i < 2; i += 1) {
          const acc = (-stiffness * position - damping * velocity) / mass;
          velocity += acc * h;
          position += velocity * h;
        }
        const progress =
          fromY !== 0 ? Math.max(0, Math.min(1, 1 - position / fromY)) : 1;
        if (Math.abs(position) < 0.08 && Math.abs(velocity) < 0.08) {
          node.style.opacity = "1";
          node.style.transform = "none";
          return;
        }
        node.style.opacity = `${Math.max(0.001, progress).toFixed(4)}`;
        node.style.transform = `translate3d(0, ${position.toFixed(3)}px, 0)`;
        rafId = window.requestAnimationFrame(step);
      };
      rafId = window.requestAnimationFrame(step);
    }, delay * 1000);

    return () => {
      window.clearTimeout(timeoutId);
      if (rafId !== 0) window.cancelAnimationFrame(rafId);
    };
  }, [damping, delay, fromY, mass, stiffness]);

  return (
    <div
      ref={ref}
      className={className}
      style={{
        opacity: 0.001,
        transform: `translate3d(0, ${fromY}px, 0)`,
        willChange: "transform, opacity",
      }}
    >
      {children}
    </div>
  );
}

export function useCountUp(
  initial: number,
  target: number,
  active: boolean,
  durationMs = 1200,
): number {
  const [value, setValue] = useState(initial);
  const hasRunRef = useRef(false);

  useEffect(() => {
    if (!active || hasRunRef.current) return;
    hasRunRef.current = true;
    if (
      initial === target ||
      window.matchMedia("(prefers-reduced-motion: reduce)").matches
    ) {
      setValue(target);
      return;
    }

    const start = performance.now();
    let frame = 0;
    const tick = (now: number) => {
      const t = Math.min(1, (now - start) / durationMs);
      const eased = 1 - Math.pow(1 - t, 3);
      setValue(Math.round(initial + (target - initial) * eased));
      if (t < 1) frame = window.requestAnimationFrame(tick);
    };
    frame = window.requestAnimationFrame(tick);
    return () => window.cancelAnimationFrame(frame);
  }, [active, durationMs, initial, target]);

  return value;
}
