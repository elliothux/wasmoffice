import type { ReactElement } from "react";
import type { LiveDocumentFormat } from "../live-protocol.js";

interface IconProps {
  readonly size?: number | undefined;
}

function Svg({
  size = 14,
  children,
}: {
  readonly size?: number | undefined;
  readonly children: ReactElement | readonly ReactElement[];
}): ReactElement {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.5"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  );
}

export function IconEdit(props: IconProps): ReactElement {
  return (
    <Svg size={props.size ?? 15}>
      <path d="M11.3 2.7L13.3 4.7L5.5 12.5H3.5V10.5L11.3 2.7Z" />
      <path d="M9.7 4.3L11.7 6.3" />
    </Svg>
  );
}

export function IconEye(props: IconProps): ReactElement {
  return (
    <Svg size={props.size ?? 15}>
      <path d="M1.8 8C3.2 5.2 5.4 3.8 8 3.8C10.6 3.8 12.8 5.2 14.2 8C12.8 10.8 10.6 12.2 8 12.2C5.4 12.2 3.2 10.8 1.8 8Z" />
      <circle cx="8" cy="8" r="2" />
    </Svg>
  );
}

export function IconRefresh(props: IconProps): ReactElement {
  return (
    <Svg size={props.size}>
      <path d="M13 8A5 5 0 1 1 11.4 4.3" />
      <path d="M13 2.5V5.5H10" />
    </Svg>
  );
}

export function IconHistory(props: IconProps): ReactElement {
  return (
    <Svg size={props.size}>
      <path d="M2.5 8A5.5 5.5 0 1 0 4.1 4.1L2.5 5.6" />
      <path d="M2.5 2.5V5.6H5.6" />
      <path d="M8 5.2V8L10 9.4" />
    </Svg>
  );
}

export function IconTarget(props: IconProps): ReactElement {
  return (
    <Svg size={props.size}>
      <circle cx="8" cy="8" r="5" />
      <circle cx="8" cy="8" r="1.5" fill="currentColor" stroke="none" />
    </Svg>
  );
}

export function IconDocument(props: IconProps): ReactElement {
  return (
    <Svg size={props.size ?? 24}>
      <path d="M4.5 2.5H9.5L12.5 5.5V13.5H4.5Z" />
      <path d="M9.5 2.5V5.5H12.5" />
      <path d="M6.5 8.5H10.5" />
      <path d="M6.5 11H9.5" />
    </Svg>
  );
}

export function IconAlertCircle(props: IconProps): ReactElement {
  return (
    <Svg size={props.size ?? 20}>
      <circle cx="8" cy="8" r="6" />
      <path d="M8 5V8.5" />
      <circle cx="8" cy="11" r="0.6" fill="currentColor" stroke="none" />
    </Svg>
  );
}

export function IconCopy(props: IconProps): ReactElement {
  return (
    <Svg size={props.size}>
      <rect x="5.5" y="5.5" width="7.5" height="7.5" rx="1.2" />
      <path d="M10.5 5.5V4.2A1.2 1.2 0 0 0 9.3 3H4.2A1.2 1.2 0 0 0 3 4.2V9.3A1.2 1.2 0 0 0 4.2 10.5H5.5" />
    </Svg>
  );
}

export function IconCheck(props: IconProps): ReactElement {
  return (
    <Svg size={props.size}>
      <path d="M3.2 8.3L6.4 11.5L12.8 4.8" />
    </Svg>
  );
}

/** WasmOffice brand mark scaled for compact DSH tab chips. */
export function IconBrandMark(props: IconProps): ReactElement {
  const size = props.size ?? 14;
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 100 100"
      fill="none"
      aria-hidden="true"
    >
      <rect width="100" height="100" rx="22" fill="#0F172A" />
      <g transform="translate(12 12) scale(0.76)" fill="#69ECBF">
        <path d="M 34 10 H 60 V 27 A 14 14 0 0 1 46 41 H 16 V 28 A 18 18 0 0 1 34 10 Z" />
        <path d="M 65 16 H 72 A 18 18 0 0 1 90 34 V 54 H 60.5 A 8 8 0 0 1 52.5 46 V 44.854 A 19 19 0 0 0 65 27 V 16 Z" />
        <path d="M 66 90 H 40 V 73 A 14 14 0 0 1 54 59 H 84 V 72 A 18 18 0 0 1 66 90 Z" />
        <path d="M 35 84 H 28 A 18 18 0 0 1 10 66 V 46 H 39.5 A 8 8 0 0 1 47.5 54 V 55.146 A 19 19 0 0 0 35 73 V 84 Z" />
      </g>
    </svg>
  );
}

/** Crisp 14px Office format badge icon for DSH right-sidebar tab chips. */
export function IconFormatBadge(props: {
  readonly format: LiveDocumentFormat | undefined;
  readonly size?: number | undefined;
}): ReactElement {
  const size = props.size ?? 14;
  if (props.format === "pptx") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 16 16"
        fill="none"
        aria-hidden="true"
      >
        <rect width="16" height="16" rx="3.5" fill="#E05A2B" />
        <rect
          x="3"
          y="4"
          width="10"
          height="6.5"
          rx="1.2"
          fill="#FFFFFF"
          fillOpacity="0.95"
        />
        <rect
          x="4.6"
          y="5.7"
          width="4.2"
          height="1.2"
          rx="0.6"
          fill="#E05A2B"
        />
        <rect
          x="4.6"
          y="7.8"
          width="6.8"
          height="1.2"
          rx="0.6"
          fill="#E05A2B"
          fillOpacity="0.55"
        />
        <path
          d="M8 10.5V12.6M5.8 12.6H10.2"
          stroke="#FFFFFF"
          strokeWidth="1.2"
          strokeLinecap="round"
        />
      </svg>
    );
  }
  if (props.format === "docx") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 16 16"
        fill="none"
        aria-hidden="true"
      >
        <rect width="16" height="16" rx="3.5" fill="#2B6BE4" />
        <path
          d="M4.2 3.2H9.2L11.8 5.8V12.8H4.2V3.2Z"
          fill="#FFFFFF"
          fillOpacity="0.95"
        />
        <path d="M9.2 3.2V5.8H11.8" fill="#BFDBFE" />
        <path
          d="M5.7 7.6H10.3M5.7 9.6H10.3M5.7 11.3H8.4"
          stroke="#2B6BE4"
          strokeWidth="1.15"
          strokeLinecap="round"
        />
      </svg>
    );
  }
  if (props.format === "xlsx") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 16 16"
        fill="none"
        aria-hidden="true"
      >
        <rect width="16" height="16" rx="3.5" fill="#1E9E5A" />
        <rect
          x="3"
          y="3.5"
          width="10"
          height="9"
          rx="1.2"
          fill="#FFFFFF"
          fillOpacity="0.95"
        />
        <path
          d="M3 6.5H13M3 9.5H13M6.8 3.5V12.5"
          stroke="#1E9E5A"
          strokeWidth="1.1"
        />
      </svg>
    );
  }
  if (props.format === "pdf") {
    return (
      <svg
        width={size}
        height={size}
        viewBox="0 0 16 16"
        fill="none"
        aria-hidden="true"
      >
        <rect width="16" height="16" rx="3.5" fill="#DC2626" />
        <path
          d="M4.2 3.2H9.2L11.8 5.8V12.8H4.2V3.2Z"
          fill="#FFFFFF"
          fillOpacity="0.95"
        />
        <path d="M9.2 3.2V5.8H11.8" fill="#FECACA" />
        <path
          d="M5.7 8.4C6.5 6.8 9.2 6.8 10 8.5C10.5 9.5 9.3 10.6 7.8 9.9C6.4 9.2 5.4 10.3 5.7 11.2"
          stroke="#DC2626"
          strokeWidth="1.2"
          strokeLinecap="round"
        />
      </svg>
    );
  }
  return <IconBrandMark size={size} />;
}
