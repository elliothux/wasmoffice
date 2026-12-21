import type { FeatureIconId } from "../../i18n/types";

interface FeatureIconProps {
  readonly id: FeatureIconId;
  readonly color: string;
  readonly className?: string;
}

export function FeatureIcon({
  id,
  color,
  className = "h-[18px] w-[18px] shrink-0",
}: FeatureIconProps) {
  switch (id) {
    case "layout":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M10 2.5L17.5 6.5L10 10.5L2.5 6.5L10 2.5Z"
            stroke={color}
            strokeWidth="1.5"
            strokeLinejoin="round"
            fill={color}
            fillOpacity="0.14"
          />
          <path
            d="M2.5 10L10 14L17.5 10M2.5 13.5L10 17.5L17.5 13.5"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      );
    case "headless":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <rect
            x="2.5"
            y="3.5"
            width="15"
            height="13"
            rx="2.4"
            stroke={color}
            strokeWidth="1.5"
            fill={color}
            fillOpacity="0.12"
          />
          <path
            d="M6 8l2.5 2L6 12M10.5 12H14"
            stroke={color}
            strokeWidth="1.55"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      );
    case "components":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <rect x="2.8" y="2.8" width="6.2" height="6.2" rx="1.6" stroke={color} strokeWidth="1.5" fill={color} fillOpacity="0.14" />
          <rect x="11" y="2.8" width="6.2" height="6.2" rx="1.6" stroke={color} strokeWidth="1.5" />
          <rect x="2.8" y="11" width="6.2" height="6.2" rx="1.6" stroke={color} strokeWidth="1.5" />
          <rect x="11" y="11" width="6.2" height="6.2" rx="1.6" stroke={color} strokeWidth="1.5" fill={color} fillOpacity="0.14" />
        </svg>
      );
    case "formula":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <rect
            x="3"
            y="3"
            width="14"
            height="14"
            rx="2.4"
            stroke={color}
            strokeWidth="1.5"
            fill={color}
            fillOpacity="0.12"
          />
          <path
            d="M11.6 6.2c-1 0-1.6.6-1.8 1.8l-.8 5.2c-.2 1-.7 1.4-1.5 1.4M7.2 9.8h4.2"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
          />
        </svg>
      );
    case "streaming":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M3.5 12.8a6.5 6.5 0 1 1 13 0"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
          />
          <path
            d="M10 12.5l3.6-3.6M6.5 15.8h7"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
          />
          <circle cx="10" cy="12.5" r="1.4" fill={color} />
        </svg>
      );
    case "plugins":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M8.5 3.5a1.6 1.6 0 1 1 3.2 0v1.2h2.8a1.5 1.5 0 0 1 1.5 1.5v2.6h1a1.6 1.6 0 1 1 0 3.2h-1v2.6a1.5 1.5 0 0 1-1.5 1.5H5.5A1.5 1.5 0 0 1 4 14.6V6.2a1.5 1.5 0 0 1 1.5-1.5h3V3.5Z"
            stroke={color}
            strokeWidth="1.45"
            strokeLinejoin="round"
            fill={color}
            fillOpacity="0.12"
          />
        </svg>
      );
    case "ai":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M10 2.6l1.7 4.7 4.7 1.7-4.7 1.7L10 15.4l-1.7-4.7L3.6 9l4.7-1.7L10 2.6Z"
            stroke={color}
            strokeWidth="1.45"
            strokeLinejoin="round"
            fill={color}
            fillOpacity="0.16"
          />
          <path
            d="M15.4 13.6l.6 1.6 1.6.6-1.6.6-.6 1.6-.6-1.6-1.6-.6 1.6-.6.6-1.6Z"
            fill={color}
          />
        </svg>
      );
    case "collab":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <circle cx="7.4" cy="7.2" r="2.6" stroke={color} strokeWidth="1.5" fill={color} fillOpacity="0.14" />
          <path
            d="M3 16c.4-2.6 2.2-4 4.4-4s4 1.4 4.4 4"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
          />
          <path
            d="M12.6 5.4a2.2 2.2 0 1 1 0 4.3M14 12.2c1.4.4 2.5 1.5 2.8 3.3"
            stroke={color}
            strokeWidth="1.45"
            strokeLinecap="round"
          />
        </svg>
      );
    case "formats":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M4.2 5.2A2.2 2.2 0 0 1 6.4 3h6.2l3.2 3.2v8.6a2.2 2.2 0 0 1-2.2 2.2H6.4a2.2 2.2 0 0 1-2.2-2.2"
            stroke={color}
            strokeWidth="1.45"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
          <path
            d="M2.5 10h7.4m0 0L7.7 7.8M9.9 10l-2.2 2.2"
            stroke={color}
            strokeWidth="1.5"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      );
    case "diff":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <rect x="2.6" y="3.5" width="6.2" height="13" rx="1.6" stroke={color} strokeWidth="1.45" fill={color} fillOpacity="0.1" />
          <rect x="11.2" y="3.5" width="6.2" height="13" rx="1.6" stroke={color} strokeWidth="1.45" />
          <path d="M4.5 7.5h2.4M4.5 10.5h2.4M13.1 7.5h2.4M13.1 10.5h2.4M13.1 13.5h1.6" stroke={color} strokeWidth="1.35" strokeLinecap="round" />
        </svg>
      );
    case "security":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <path
            d="M10 2.6l6 2.3v4.8c0 3.7-2.4 6.5-6 7.7-3.6-1.2-6-4-6-7.7V4.9l6-2.3Z"
            stroke={color}
            strokeWidth="1.5"
            strokeLinejoin="round"
            fill={color}
            fillOpacity="0.14"
          />
          <path
            d="M7.5 10.1l1.7 1.7 3.4-3.5"
            stroke={color}
            strokeWidth="1.55"
            strokeLinecap="round"
            strokeLinejoin="round"
          />
        </svg>
      );
    case "providers":
      return (
        <svg viewBox="0 0 20 20" fill="none" aria-hidden="true" className={className}>
          <circle cx="10" cy="10" r="7.2" stroke={color} strokeWidth="1.45" fill={color} fillOpacity="0.1" />
          <ellipse cx="10" cy="10" rx="3.1" ry="7.2" stroke={color} strokeWidth="1.35" />
          <path d="M3.2 10h13.6" stroke={color} strokeWidth="1.35" strokeLinecap="round" />
        </svg>
      );
  }
}
