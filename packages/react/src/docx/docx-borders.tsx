import { useState } from "react";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type {
  DocxBorderSide,
  DocxBorderStyle,
  DocxBorderEdit,
  DocxBorderPatch,
  DocxCellBorders,
  DocxTableBorders,
} from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon, type IconName } from "@wasmoffice/ui/icons";
import { borderThemeOptions } from "./docx-border-themes.js";

const borderIcons = {
  all: "border-all",
  top: "border-top",
  right: "border-right",
  bottom: "border-bottom",
  left: "border-left",
  insideH: "border-inside-horizontal",
  insideV: "border-inside-vertical",
  tl2br: "border-all",
  tr2bl: "border-all",
} as const satisfies Record<DocxBorderSide | "all", IconName>;

export function DocxBorders({
  controller,
  state,
  editor,
  cell,
  table,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  cell: DocxCellBorders;
  table?: DocxTableBorders;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const themes = borderThemeOptions(t);
  const styles = [
    ["single", t.pageBorderSingle],
    ["double", t.pageBorderDouble],
    ["dashed", t.dashRegular],
    ["dotted", t.dashDotted],
    ["dashSmallGap", t.tableBorderSmallDash],
    ["dotDash", t.dashDot],
    ["dotDotDash", t.tableBorderDotDotDash],
  ] as const;
  const [scope, setScope] = useState<"cellBorders" | "tableBorders">(
      "cellBorders",
    ),
    [side, setSide] = useState<DocxBorderSide | "all">("all"),
    [style, setStyle] = useState<DocxBorderStyle["style"]>("single"),
    [width, setWidth] = useState("0.5"),
    [color, setColor] = useState("#000000"),
    [themeColor, setThemeColor] = useState<DocxBorderEdit["themeColor"]>(null);
  const values: DocxBorderPatch =
    scope === "tableBorders" && table ? table : cell;
  const sides: DocxBorderSide[] = [
    "top",
    "right",
    "bottom",
    "left",
    ...(scope === "tableBorders"
      ? (["insideH", "insideV"] as const)
      : (["tl2br", "tr2bl"] as const)),
  ];
  const selected =
    side === "all"
      ? sides.filter((value) => value !== "tl2br" && value !== "tr2bl")
      : sides.filter((value) => value === side);
  const apply = (kind: "set" | "clear" | "inherit") => {
    const target = controller.commands.captureTarget();
    if (!target) return;
    const value: DocxBorderPatch = {};
    for (const side of selected)
      value[side] =
        kind === "inherit"
          ? null
          : {
              style: kind === "clear" ? "single" : style,
              width: kind === "clear" ? 0 : Number(width),
              color: color.slice(1),
              ...(kind === "set" && themeColor ? { themeColor } : {}),
            };
    controller.run(() =>
      editor.tables.editTable({ action: scope, value }, () =>
        controller.commands.assertTarget(target),
      ),
    );
  };
  const labels = {
    top: t.topCellBorder,
    right: t.rightCellBorder,
    bottom: t.bottomCellBorder,
    left: t.leftCellBorder,
    insideH: t.insideHorizontalBorder,
    insideV: t.insideVerticalBorder,
    tl2br: t.diagonalDownRightBorder,
    tr2bl: t.diagonalDownLeftBorder,
  };
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="border-all" />
        {table ? t.tableBorders : t.cellBorders}
      </legend>
      {table && (
        <label>
          {t.borderTarget}
          <select
            aria-label={t.borderTarget}
            value={scope}
            onChange={(event) => {
              if (
                event.currentTarget.value === "tableBorders" ||
                event.currentTarget.value === "cellBorders"
              ) {
                setScope(event.currentTarget.value);
                setSide("all");
              }
            }}
          >
            <option value="cellBorders">{t.cellBorders}</option>
            <option value="tableBorders">{t.tableBorders}</option>
          </select>
        </label>
      )}
      <label>
        {t.borderSide}
        <select
          className="wasmoffice-docx-border-sides"
          aria-label={t.borderSide}
          value={side}
          onChange={(event) => {
            const value = event.currentTarget.value;
            const found = sides.find((side) => side === value);
            if (value === "all") setSide("all");
            else if (found) setSide(found);
          }}
        >
          <option value="all">
            <Icon name={borderIcons.all} />
            {t.allBorders}
          </option>
          {sides.map((side) => (
            <option key={side} value={side}>
              <Icon name={borderIcons[side]} />
              {labels[side]}
            </option>
          ))}
        </select>
      </label>
      <p>
        {selected
          .map((side) => {
            const value = values[side];
            return `${labels[side]}: ${value ? `${styles.find(([style]) => style === value.style)![1]} ${value.width} pt #${value.color}` : t.mixed}`;
          })
          .join("; ")}
      </p>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          apply("set");
        }}
      >
        <label>
          {t.pageBorderStyle}
          <select
            aria-label={t.pageBorderStyle}
            value={style}
            onChange={(event) => {
              const next = styles.find(
                ([value]) => value === event.currentTarget.value,
              );
              if (next) setStyle(next[0]);
            }}
          >
            {styles.map(([value, label]) => (
              <option key={value} value={value}>
                {label}
              </option>
            ))}
          </select>
        </label>
        <label>
          {t.shapeLineWidth}
          <input
            type="number"
            min={0.25}
            max={12}
            step={0.125}
            required
            value={width}
            onChange={(event) => setWidth(event.currentTarget.value)}
          />
        </label>
        <label>
          {t.themeColorSlot}
          <select
            value={themeColor ?? ""}
            onChange={(event) =>
              setThemeColor(
                themes.find(
                  ([slot]) => (slot ?? "") === event.currentTarget.value,
                )?.[0] ?? null,
              )
            }
          >
            {themes.map(([slot, label]) => (
              <option key={slot ?? ""} value={slot ?? ""}>
                {label}
              </option>
            ))}
          </select>
        </label>
        <label>
          {t.textColor}
          <input
            type="color"
            value={color}
            onChange={(event) => {
              setColor(event.currentTarget.value);
              setThemeColor(null);
            }}
          />
        </label>
        <button
          type="submit"
          aria-label={`${t.apply} ${table ? t.tableBorders : t.cellBorders}`}
        >
          <Icon name="check" />
          {t.apply}
        </button>
        <button
          type="button"
          onMouseDown={(event) => event.preventDefault()}
          onClick={() => apply("clear")}
        >
          <Icon name="eraser" />
          {t.noTableBorder}
        </button>
        <button
          type="button"
          onMouseDown={(event) => event.preventDefault()}
          onClick={() => apply("inherit")}
        >
          <Icon name="format-painter" />
          {t.inheritStyleProperty}
        </button>
      </form>
    </fieldset>
  );
}
