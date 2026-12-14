const panes = ["topLeft", "topRight", "bottomLeft", "bottomRight"] as const;

export type XlsxPane = (typeof panes)[number];

export interface XlsxSplitPane {
  xSplit: number;
  ySplit: number;
  topLeftCell: string;
  primaryCell: string;
  activePane: XlsxPane;
}

export interface XlsxSplitScroll {
  rightScroll: number;
  bottomScroll: number;
  activePane: XlsxPane;
}

export interface XlsxSplitViewport extends XlsxSplitScroll {
  x: number;
  y: number;
}

export interface XlsxSplitEdit {
  action: "splitPanes";
  xSplit: number;
  ySplit: number;
  topLeftCell?: string;
  activePane?: XlsxPane;
}

export function checkXlsxSplit(change: Record<string, unknown>): void {
  if (
    ![change.xSplit, change.ySplit].every(
      (length) =>
        typeof length === "number" &&
        Number.isFinite(length) &&
        length >= 0 &&
        length <= 20_000_000_000,
    ) ||
    (change.activePane !== undefined &&
      !panes.some((pane) => pane === change.activePane)) ||
    (change.topLeftCell !== undefined &&
      (typeof change.topLeftCell !== "string" ||
        !/^[A-Za-z]{1,3}[1-9]\d{0,6}$/.test(change.topLeftCell)))
  )
    throw new Error("Invalid worksheet split pane");
}
