import { useCallback, useEffect, useRef, useState } from "react";

const DEFAULT_CHARS =
  "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789!@#$%^&*()_+[]{}|;:,.<>?~";

function mapRange(
  value: number,
  inMin: number,
  inMax: number,
  outMin: number,
  outMax: number,
): number {
  if (inMin === inMax) return outMin;
  return outMin + ((value - inMin) / (inMax - inMin)) * (outMax - outMin);
}

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(value, max));
}

function makeScrambled(text: string, charset: string): string {
  let out = "";
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (ch === " " || ch === "·") {
      out += ch;
    } else if (/[^\x20-\x7E]/.test(ch ?? "")) {
      out += ch;
    } else {
      out += charset[Math.floor(Math.random() * charset.length)] ?? ch;
    }
  }
  return out;
}

interface ScrambleTextProps {
  text: string;
  trigger?: "inView" | "appear" | "hover";
  scrambledLetters?: number;
  speed?: number;
  delay?: number;
  scrambledColor?: string;
  className?: string;
}

export function ScrambleText({
  text,
  trigger = "inView",
  scrambledLetters = 6,
  speed = 80,
  delay = 0,
  scrambledColor = "#69ecbf",
  className,
}: ScrambleTextProps) {
  const ref = useRef<HTMLSpanElement>(null);
  const rafRef = useRef<number | null>(null);
  const intervalRef = useRef<number | null>(null);
  const timeoutRef = useRef<number | null>(null);
  const hasPlayedRef = useRef(false);

  const [progress, setProgress] = useState(1);
  const [scrambled, setScrambled] = useState(() =>
    makeScrambled(text, DEFAULT_CHARS),
  );

  const stepSec = mapRange(speed, 1, 100, 0.2, 0.002);
  const durationMs = Math.max(
    180,
    stepSec * (text.length + scrambledLetters) * 1000,
  );

  const stopAll = useCallback(() => {
    if (timeoutRef.current !== null) {
      window.clearTimeout(timeoutRef.current);
      timeoutRef.current = null;
    }
    if (intervalRef.current !== null) {
      window.clearInterval(intervalRef.current);
      intervalRef.current = null;
    }
    if (rafRef.current !== null) {
      window.cancelAnimationFrame(rafRef.current);
      rafRef.current = null;
    }
  }, []);

  const play = useCallback(() => {
    stopAll();
    if (
      typeof window !== "undefined" &&
      window.matchMedia("(prefers-reduced-motion: reduce)").matches
    ) {
      setProgress(1);
      return;
    }
    setProgress(0);
    setScrambled(makeScrambled(text, DEFAULT_CHARS));
    timeoutRef.current = window.setTimeout(() => {
      intervalRef.current = window.setInterval(() => {
        setScrambled(makeScrambled(text, DEFAULT_CHARS));
      }, stepSec * 1000);

      const start = performance.now();
      const tick = (now: number) => {
        const p = clamp((now - start) / durationMs, 0, 1);
        setProgress(p);
        if (p < 1) {
          rafRef.current = window.requestAnimationFrame(tick);
        } else {
          if (intervalRef.current !== null) {
            window.clearInterval(intervalRef.current);
            intervalRef.current = null;
          }
          rafRef.current = null;
        }
      };
      rafRef.current = window.requestAnimationFrame(tick);
    }, delay * 1000);
  }, [delay, durationMs, stepSec, stopAll, text]);

  useEffect(() => {
    if (trigger === "appear") {
      play();
    }
    return stopAll;
  }, [play, stopAll, trigger]);

  useEffect(() => {
    if (trigger !== "inView") return;
    const node = ref.current;
    if (!node) return;
    const observer = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (entry.isIntersecting && !hasPlayedRef.current) {
            hasPlayedRef.current = true;
            play();
            observer.disconnect();
          }
        }
      },
      { threshold: 0.15 },
    );
    observer.observe(node);
    return () => observer.disconnect();
  }, [play, trigger]);

  const handleMouseEnter = () => {
    if (trigger === "hover") play();
  };

  if (progress >= 1) {
    return (
      <span ref={ref} className={className} onMouseEnter={handleMouseEnter}>
        {text}
      </span>
    );
  }

  const revealEnd = clamp(
    mapRange(progress, 0, 1, -scrambledLetters, text.length),
    0,
    text.length,
  );
  const scrambleEnd = clamp(
    mapRange(progress, 0, 1, 0, text.length + scrambledLetters),
    0,
    text.length,
  );
  const revealedPart = text.slice(0, Math.floor(revealEnd));
  const scrambledPart = scrambled.slice(
    Math.floor(revealEnd),
    Math.floor(scrambleEnd),
  );
  const hiddenPart = text.slice(Math.floor(scrambleEnd));

  return (
    <span ref={ref} className={className} onMouseEnter={handleMouseEnter}>
      {revealedPart}
      {scrambledPart ? (
        <span style={{ color: scrambledColor }}>{scrambledPart}</span>
      ) : null}
      {hiddenPart ? <span style={{ opacity: 0 }}>{hiddenPart}</span> : null}
    </span>
  );
}
