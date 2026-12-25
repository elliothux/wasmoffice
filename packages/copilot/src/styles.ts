import type { CSSProperties } from "react";

export const palette = {
  surface: "#ffffff",
  surfaceMuted: "#f8fafc",
  surfaceSubtle: "#f1f5f9",
  border: "#e2e8f0",
  borderStrong: "#cbd5e1",
  ink: "#0f172a",
  inkMuted: "#475569",
  inkSubtle: "#64748b",
  accent: "#2563eb",
  accentSoft: "#eff6ff",
  accentBorder: "#bfdbfe",
  success: "#0f766e",
  successSoft: "#f0fdfa",
  successBorder: "#99f6e4",
  warn: "#b45309",
  warnSoft: "#fffbeb",
  warnBorder: "#fde68a",
  danger: "#b91c1c",
  dangerSoft: "#fef2f2",
  dangerBorder: "#fecaca",
} as const;

export const panelRootStyle: CSSProperties = {
  display: "flex",
  flexDirection: "column",
  height: "100%",
  minHeight: 0,
  background: palette.surface,
  color: palette.ink,
  fontFamily:
    'system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif',
  fontSize: "12px",
  lineHeight: 1.45,
  overflow: "hidden",
};

export const headerStyle: CSSProperties = {
  display: "flex",
  alignItems: "center",
  justifyContent: "space-between",
  gap: "6px",
  padding: "8px 10px",
  borderBottom: `1px solid ${palette.border}`,
  background: palette.surface,
  flexShrink: 0,
};

export const iconBtnStyle: CSSProperties = {
  appearance: "none",
  border: `1px solid ${palette.border}`,
  background: palette.surface,
  color: palette.inkMuted,
  borderRadius: "6px",
  padding: "3px 6px",
  fontSize: "11px",
  fontWeight: 500,
  cursor: "pointer",
  display: "inline-flex",
  alignItems: "center",
  gap: "4px",
};

export const activeIconBtnStyle: CSSProperties = {
  ...iconBtnStyle,
  borderColor: palette.accentBorder,
  background: palette.accentSoft,
  color: palette.accent,
};

export const pillButtonStyle: CSSProperties = {
  appearance: "none",
  border: `1px solid ${palette.border}`,
  background: palette.surfaceMuted,
  color: palette.ink,
  borderRadius: "999px",
  padding: "2px 8px",
  fontSize: "11px",
  fontWeight: 500,
  cursor: "pointer",
  maxWidth: "140px",
  overflow: "hidden",
  textOverflow: "ellipsis",
  whiteSpace: "nowrap",
};

export const drawerStyle: CSSProperties = {
  display: "flex",
  flexDirection: "column",
  gap: "8px",
  padding: "10px",
  borderBottom: `1px solid ${palette.border}`,
  background: palette.surfaceMuted,
  maxHeight: "48%",
  overflowY: "auto",
  flexShrink: 0,
};

export const fieldLabelStyle: CSSProperties = {
  display: "flex",
  flexDirection: "column",
  gap: "3px",
  fontSize: "11px",
  fontWeight: 500,
  color: palette.inkMuted,
};

export const inputStyle: CSSProperties = {
  width: "100%",
  boxSizing: "border-box",
  padding: "5px 7px",
  fontSize: "12px",
  border: `1px solid ${palette.borderStrong}`,
  borderRadius: "6px",
  background: palette.surface,
  color: palette.ink,
};

export const primaryButtonStyle: CSSProperties = {
  appearance: "none",
  border: `1px solid ${palette.accent}`,
  background: palette.accent,
  color: "#ffffff",
  borderRadius: "6px",
  padding: "5px 10px",
  fontSize: "11px",
  fontWeight: 600,
  cursor: "pointer",
};

export const dangerButtonStyle: CSSProperties = {
  appearance: "none",
  border: `1px solid ${palette.dangerBorder}`,
  background: palette.dangerSoft,
  color: palette.danger,
  borderRadius: "6px",
  padding: "5px 10px",
  fontSize: "11px",
  fontWeight: 600,
  cursor: "pointer",
};

export const streamAreaStyle: CSSProperties = {
  flex: 1,
  minHeight: 0,
  overflowY: "auto",
  padding: "10px",
  display: "flex",
  flexDirection: "column",
  gap: "10px",
};

export const userBubbleStyle: CSSProperties = {
  alignSelf: "flex-end",
  maxWidth: "90%",
  padding: "8px 10px",
  borderRadius: "10px 10px 2px 10px",
  background: palette.accentSoft,
  border: `1px solid ${palette.accentBorder}`,
  color: palette.ink,
  display: "flex",
  flexDirection: "column",
  gap: "5px",
  wordBreak: "break-word",
};

export const assistantBubbleStyle: CSSProperties = {
  alignSelf: "stretch",
  padding: "8px 10px",
  borderRadius: "10px 10px 10px 2px",
  background: palette.surfaceMuted,
  border: `1px solid ${palette.border}`,
  color: palette.ink,
  display: "flex",
  flexDirection: "column",
  gap: "6px",
  wordBreak: "break-word",
};

export const cardStyle: CSSProperties = {
  padding: "8px",
  borderRadius: "8px",
  border: `1px solid ${palette.accentBorder}`,
  background: palette.accentSoft,
  display: "flex",
  flexDirection: "column",
  gap: "6px",
};

export const composerWrapStyle: CSSProperties = {
  position: "relative",
  borderTop: `1px solid ${palette.border}`,
  padding: "8px 10px",
  background: palette.surface,
  display: "flex",
  flexDirection: "column",
  gap: "6px",
  flexShrink: 0,
};

export const kbdStyle: CSSProperties = {
  display: "inline-block",
  padding: "0 4px",
  borderRadius: "4px",
  border: `1px solid ${palette.borderStrong}`,
  background: palette.surface,
  fontSize: "10px",
  fontFamily: "ui-monospace, SFMono-Regular, Menlo, monospace",
  color: palette.inkMuted,
};
