import type { CSSProperties } from "react";
import type { Theme } from "./types.js";

export type NoticeControlId = "dismiss" | "close" | "dialog-primary";

export interface ImportNoticeTokens {
  readonly surface: string;
  readonly subtle: string;
  readonly ink: string;
  readonly muted: string;
  readonly faint: string;
  readonly line: string;
  readonly accent: string;
  readonly accentHover: string;
  readonly onAccent: string;
  readonly danger: string;
  readonly dangerSoft: string;
  readonly dangerLine: string;
  readonly hover: string;
  readonly tonalBg: string;
  readonly tonalHover: string;
  readonly backdrop: string;
  readonly shadowSm: string;
  readonly shadowLg: string;
  readonly warning: string;
}

const FONT_STACK =
  'Inter, "SF Pro Text", -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Hiragino Sans GB", "Microsoft YaHei", "Noto Sans SC", sans-serif';

export function getImportNoticeTokens(
  theme: Theme | undefined,
): ImportNoticeTokens {
  if (theme === "dark") {
    return {
      surface: "var(--wasmoffice-ui-surface, #17181b)",
      subtle: "var(--wasmoffice-ui-subtle, #1c1d21)",
      ink: "var(--wasmoffice-ui-ink, #e7e7ea)",
      muted: "var(--wasmoffice-ui-muted, #9a9ba3)",
      faint: "var(--wasmoffice-ui-faint, #72747d)",
      line: "var(--wasmoffice-ui-line, #2a2b31)",
      accent: "var(--wasmoffice-ui-accent, #8a92f0)",
      accentHover: "#9aa1f4",
      onAccent: "var(--wasmoffice-ui-on-accent, #0f1012)",
      danger: "var(--wasmoffice-ui-danger, #f28b82)",
      dangerSoft: "rgba(242, 139, 130, 0.12)",
      dangerLine: "rgba(242, 139, 130, 0.28)",
      hover: "var(--wasmoffice-ui-hover, rgba(255, 255, 255, 0.06))",
      tonalBg: "rgba(255, 255, 255, 0.1)",
      tonalHover: "rgba(255, 255, 255, 0.16)",
      backdrop: "rgba(12, 13, 16, 0.56)",
      shadowSm: "var(--wasmoffice-ui-shadow-sm, 0 1px 2px rgba(0, 0, 0, 0.3))",
      shadowLg:
        "var(--wasmoffice-ui-shadow-lg, 0 0 0 1px rgba(255, 255, 255, 0.07), 0 18px 44px -10px rgba(0, 0, 0, 0.6), 0 4px 12px -4px rgba(0, 0, 0, 0.4))",
      warning: "#f0b429",
    };
  }
  return {
    surface: "var(--wasmoffice-ui-surface, #ffffff)",
    subtle: "var(--wasmoffice-ui-subtle, #f8f8f9)",
    ink: "var(--wasmoffice-ui-ink, #1c1d21)",
    muted: "var(--wasmoffice-ui-muted, #686a72)",
    faint: "var(--wasmoffice-ui-faint, #8f929b)",
    line: "var(--wasmoffice-ui-line, #e6e6ea)",
    accent: "var(--wasmoffice-ui-accent, #5e6ad2)",
    accentHover: "#4f5bc2",
    onAccent: "var(--wasmoffice-ui-on-accent, #ffffff)",
    danger: "var(--wasmoffice-ui-danger, #cf3f35)",
    dangerSoft: "rgba(207, 63, 53, 0.07)",
    dangerLine: "rgba(207, 63, 53, 0.22)",
    hover: "var(--wasmoffice-ui-hover, rgba(24, 25, 31, 0.05))",
    tonalBg: "rgba(24, 25, 31, 0.06)",
    tonalHover: "rgba(24, 25, 31, 0.1)",
    backdrop: "rgba(12, 13, 16, 0.36)",
    shadowSm:
      "var(--wasmoffice-ui-shadow-sm, 0 1px 2px rgba(16, 17, 22, 0.06))",
    shadowLg:
      "var(--wasmoffice-ui-shadow-lg, 0 0 0 1px rgba(16, 17, 22, 0.06), 0 18px 44px -10px rgba(16, 17, 22, 0.24), 0 4px 12px -4px rgba(16, 17, 22, 0.1))",
    warning: "#e3a008",
  };
}

export interface ImportNoticeStyles {
  readonly backdrop: CSSProperties;
  readonly dialog: CSSProperties;
  readonly dialogHeader: CSSProperties;
  readonly dialogTitle: CSSProperties;
  readonly dialogCloseButton: CSSProperties;
  readonly hero: CSSProperties;
  readonly heroFormat: CSSProperties;
  readonly heroExt: CSSProperties;
  readonly heroArrow: CSSProperties;
  readonly dialogHint: CSSProperties;
  readonly diffDetails: CSSProperties;
  readonly diffSummary: CSSProperties;
  readonly diffList: CSSProperties;
  readonly diffItem: CSSProperties;
  readonly diffDot: (severity: "info" | "warning" | "error") => CSSProperties;
  readonly diffText: CSSProperties;
  readonly diffLabel: CSSProperties;
  readonly dialogError: CSSProperties;
  readonly dialogFooter: CSSProperties;
  readonly secondaryButton: CSSProperties;
  readonly dialogPrimaryButton: (pending: boolean) => CSSProperties;
}

export function createImportNoticeStyles(
  tokens: ImportNoticeTokens,
  hovered: NoticeControlId | null,
): ImportNoticeStyles {
  const severityColor = (severity: "info" | "warning" | "error"): string => {
    if (severity === "error") return tokens.danger;
    if (severity === "warning") return tokens.warning;
    return tokens.accent;
  };

  const baseButton: CSSProperties = {
    boxSizing: "border-box",
    appearance: "none",
    display: "inline-flex",
    alignItems: "center",
    justifyContent: "center",
    gap: 6,
    margin: 0,
    fontFamily: FONT_STACK,
    fontSize: 12,
    fontWeight: 500,
    lineHeight: 1,
    borderRadius: 6,
    whiteSpace: "nowrap",
    flexShrink: 0,
    transition:
      "background-color 120ms cubic-bezier(0.2, 0, 0, 1), color 120ms cubic-bezier(0.2, 0, 0, 1), opacity 120ms cubic-bezier(0.2, 0, 0, 1)",
  };

  return {
    backdrop: {
      position: "fixed",
      inset: 0,
      zIndex: 40,
      background: tokens.backdrop,
      backdropFilter: "blur(3px)",
      WebkitBackdropFilter: "blur(3px)",
    } satisfies CSSProperties,

    dialog: {
      boxSizing: "border-box",
      position: "fixed",
      left: "50%",
      top: "50%",
      zIndex: 41,
      width: "min(340px, 90vw)",
      maxHeight: "86vh",
      overflowY: "auto",
      padding: 20,
      transform: "translate(-50%, -50%)",
      borderRadius: 14,
      background: tokens.surface,
      color: tokens.ink,
      boxShadow: tokens.shadowLg,
      fontFamily: FONT_STACK,
      fontSize: 13,
      lineHeight: 1.45,
      fontFeatureSettings: '"cv11", "ss01"',
      WebkitFontSmoothing: "antialiased",
      outline: "none",
    } satisfies CSSProperties,

    dialogHeader: {
      display: "flex",
      alignItems: "center",
      justifyContent: "space-between",
      gap: 8,
      marginBottom: 14,
    } satisfies CSSProperties,

    dialogTitle: {
      margin: 0,
      fontSize: 14,
      fontWeight: 600,
      letterSpacing: "-0.01em",
      lineHeight: 1.35,
      color: tokens.ink,
    } satisfies CSSProperties,

    dialogCloseButton: {
      ...baseButton,
      width: 24,
      height: 24,
      padding: 0,
      border: "none",
      borderRadius: 6,
      background: hovered === "dismiss" ? tokens.hover : "transparent",
      color: hovered === "dismiss" ? tokens.ink : tokens.faint,
      cursor: "pointer",
    } satisfies CSSProperties,

    hero: {
      boxSizing: "border-box",
      display: "flex",
      alignItems: "center",
      justifyContent: "center",
      gap: 18,
      padding: "20px 16px",
      borderRadius: 10,
      background: tokens.subtle,
    } satisfies CSSProperties,

    heroFormat: {
      display: "flex",
      flexDirection: "column",
      alignItems: "center",
      gap: 6,
      minWidth: 56,
    } satisfies CSSProperties,

    heroExt: {
      fontSize: 12,
      fontWeight: 600,
      lineHeight: 1.2,
      color: tokens.ink,
      letterSpacing: "-0.01em",
    } satisfies CSSProperties,

    heroArrow: {
      display: "inline-flex",
      alignItems: "center",
      justifyContent: "center",
      color: tokens.faint,
      marginBottom: 18,
      flex: "none",
    } satisfies CSSProperties,

    dialogHint: {
      margin: "12px 0 0",
      fontSize: 12,
      lineHeight: 1.45,
      color: tokens.muted,
      textAlign: "center",
    } satisfies CSSProperties,

    diffDetails: {
      marginTop: 12,
    } satisfies CSSProperties,

    diffSummary: {
      cursor: "pointer",
      userSelect: "none",
      fontSize: 12,
      lineHeight: 1.4,
      color: tokens.faint,
      textAlign: "center",
      padding: "2px 4px",
    } satisfies CSSProperties,

    diffList: {
      margin: "8px 0 0",
      padding: "10px 12px",
      listStyle: "none",
      display: "flex",
      flexDirection: "column",
      gap: 6,
      borderRadius: 8,
      background: tokens.subtle,
    } satisfies CSSProperties,

    diffItem: {
      display: "flex",
      alignItems: "flex-start",
      gap: 8,
      fontSize: 11.5,
      lineHeight: 1.45,
      color: tokens.muted,
      overflowWrap: "anywhere",
    } satisfies CSSProperties,

    diffDot: (severity: "info" | "warning" | "error"): CSSProperties => ({
      width: 6,
      height: 6,
      borderRadius: "50%",
      marginTop: 5,
      flex: "none",
      background: severityColor(severity),
    }),

    diffText: {
      minWidth: 0,
      flex: 1,
    } satisfies CSSProperties,

    diffLabel: {
      fontWeight: 500,
      color: tokens.ink,
    } satisfies CSSProperties,

    dialogError: {
      margin: "12px 0 0",
      padding: "8px 10px",
      borderRadius: 8,
      background: tokens.dangerSoft,
      border: `1px solid ${tokens.dangerLine}`,
      color: tokens.danger,
      fontSize: 12,
      lineHeight: 1.4,
      overflowWrap: "anywhere",
    } satisfies CSSProperties,

    dialogFooter: {
      display: "flex",
      justifyContent: "flex-end",
      alignItems: "center",
      gap: 8,
      marginTop: 18,
    } satisfies CSSProperties,

    secondaryButton: {
      ...baseButton,
      height: 30,
      padding: "0 14px",
      border: "none",
      borderRadius: 8,
      background: hovered === "close" ? tokens.tonalHover : tokens.tonalBg,
      color: tokens.ink,
      boxShadow: "none",
      cursor: "pointer",
    } satisfies CSSProperties,

    dialogPrimaryButton: (pending: boolean): CSSProperties => ({
      ...baseButton,
      height: 30,
      padding: "0 14px",
      border: "none",
      borderRadius: 8,
      background:
        hovered === "dialog-primary" && !pending
          ? tokens.accentHover
          : tokens.accent,
      color: tokens.onAccent,
      boxShadow: `${tokens.shadowSm}, inset 0 1px 0 rgba(255, 255, 255, 0.14)`,
      cursor: pending ? "wait" : "pointer",
      opacity: pending ? 0.65 : 1,
    }),
  };
}
