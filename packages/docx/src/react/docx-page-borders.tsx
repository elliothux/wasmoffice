import { useTargetDraftState } from "@open-document/ui/target-draft";
import type { DocxPageBorders, DocxPageBorder } from "../web/foundation.js";
import type { UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { borderThemeOptions } from "./docx-border-themes.js";
import { Icon } from "@open-document/ui/icons";

export function DocxPageBordersForm({
  value,
  reason,
  disabled,
  state,
  apply,
}: {
  value: DocxPageBorders;
  reason: string;
  disabled: boolean;
  state: UiSnapshot;
  apply: (value: DocxPageBorders | null) => void;
}) {
  const t = messages(state.locale);
  const [draft, setDraft] = useTargetDraftState("", value);
  const themeColors = borderThemeOptions(t);
  const sides: [DocxPageBorder["side"], string][] = [
    ["top", t.pageBorderTop],
    ["left", t.pageBorderLeft],
    ["bottom", t.pageBorderBottom],
    ["right", t.pageBorderRight],
  ];
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        apply(draft);
      }}
    >
      <fieldset disabled={disabled || !!reason}>
        <legend>
          <Icon name="border-all" />
          {t.pageBorders}
        </legend>
        <label>
          {t.pageBorderOffset}
          <select
            aria-label={t.pageBorderOffset}
            value={draft.offsetFrom}
            onChange={(event) =>
              setDraft({
                ...draft,
                offsetFrom:
                  event.currentTarget.value === "page" ? "page" : "text",
              })
            }
          >
            <option value="page">{t.pageBorderPage}</option>
            <option value="text">{t.pageBorderText}</option>
          </select>
        </label>
        <label>
          {t.pageBorderDisplay}
          <select
            aria-label={t.pageBorderDisplay}
            value={draft.display}
            onChange={(event) => {
              const display = (
                ["allPages", "firstPage", "notFirstPage"] as const
              ).find((value) => value === event.currentTarget.value);
              if (display) setDraft({ ...draft, display });
            }}
          >
            <option value="allPages">{t.pageBorderAll}</option>
            <option value="firstPage">{t.pageBorderFirst}</option>
            <option value="notFirstPage">{t.pageBorderOther}</option>
          </select>
        </label>
        <label>
          {t.pageBorderLayer}
          <select
            aria-label={t.pageBorderLayer}
            value={draft.zOrder}
            onChange={(event) =>
              setDraft({
                ...draft,
                zOrder: event.currentTarget.value === "back" ? "back" : "front",
              })
            }
          >
            <option value="front">{t.pageBorderFront}</option>
            <option value="back">{t.pageBorderBack}</option>
          </select>
        </label>
        {sides.map(([side, label]) => {
          const active = draft.sides.find((border) => border.side === side);
          const border = active ?? {
            side,
            style: "single" as const,
            color: "000000",
            themeColor: null,
            width: 1,
            space: 24,
          };
          const update = (border: DocxPageBorder | undefined) =>
            setDraft({
              ...draft,
              sides: [
                ...draft.sides.filter((item) => item.side !== side),
                ...(border ? [border] : []),
              ],
            });
          return (
            <fieldset key={side}>
              <legend>{label}</legend>
              <label>
                <input
                  type="checkbox"
                  checked={!!active}
                  onChange={(event) =>
                    update(event.currentTarget.checked ? border : undefined)
                  }
                />
                {t.pageBorderEnabled}
              </label>
              <label>
                {t.themeColorSlot}
                <select
                  disabled={!active}
                  value={border.themeColor ?? ""}
                  onChange={(event) =>
                    update({
                      ...border,
                      themeColor:
                        themeColors.find(
                          ([slot]) =>
                            (slot ?? "") === event.currentTarget.value,
                        )?.[0] ?? null,
                    })
                  }
                >
                  {themeColors.map(([slot, label]) => (
                    <option key={slot ?? ""} value={slot ?? ""}>
                      {label}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                {t.pageBorderColor}
                <input
                  type="color"
                  disabled={!active}
                  value={`#${border.color}`}
                  onChange={(event) =>
                    update({
                      ...border,
                      color: event.currentTarget.value.slice(1),
                      themeColor: null,
                    })
                  }
                />
              </label>
              <label>
                {t.pageBorderStyle}
                <select
                  disabled={!active}
                  value={border.style}
                  onChange={(event) => {
                    const style = (
                      ["single", "double", "dashed", "dotted"] as const
                    ).find((style) => style === event.currentTarget.value);
                    if (style) update({ ...border, style });
                  }}
                >
                  <option value="single">{t.pageBorderSingle}</option>
                  <option value="double">{t.pageBorderDouble}</option>
                  <option value="dashed">{t.dashRegular}</option>
                  <option value="dotted">{t.dashDotted}</option>
                </select>
              </label>
              <label>
                {t.pageBorderWidth}
                <input
                  type="number"
                  disabled={!active}
                  min={0.25}
                  max={12}
                  step={0.125}
                  required
                  value={Number.isFinite(border.width) ? border.width : ""}
                  onChange={(event) =>
                    update({
                      ...border,
                      width: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
              <label>
                {t.pageBorderSpace}
                <input
                  type="number"
                  disabled={!active}
                  min={0}
                  max={31}
                  step={1}
                  required
                  value={Number.isFinite(border.space) ? border.space : ""}
                  onChange={(event) =>
                    update({
                      ...border,
                      space: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
            </fieldset>
          );
        })}
        <button type="submit">
          <Icon name="check" />
          {t.applyPageBorders}
        </button>
        <button type="button" onClick={() => apply(null)}>
          <Icon name="trash" />
          {t.removePageBorders}
        </button>
      </fieldset>
      {reason && <p>{reason}</p>}
    </form>
  );
}
