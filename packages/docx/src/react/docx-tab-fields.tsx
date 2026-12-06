import type { TabStop } from "../web/foundation.js";
import type { UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";
import { CommitNumberInput } from "@open-document/ui/commit-number-input";
import { tabStopCount } from "@open-document/wasm/engine-source";

export function DocxTabFields({
  draft,
  editStops,
  locale,
  prefix = "",
  commitPositions = false,
  allowAdd = true,
}: {
  draft: TabStop[];
  editStops: (edit: (stops: TabStop[]) => TabStop[]) => void;
  locale: UiSnapshot["locale"];
  prefix?: string;
  commitPositions?: boolean;
  allowAdd?: boolean;
}) {
  const t = messages(locale);
  const update = (index: number, change: Partial<TabStop>) =>
    editStops((stops) => {
      const stop = stops[index];
      if (
        !stop ||
        (change.position !== undefined &&
          commitPositions &&
          stops.some(
            (other, i) => i !== index && other.position === change.position,
          )) ||
        (stop.align === "bar" &&
          !change.align &&
          change.leader &&
          change.leader !== "none")
      )
        return stops;
      return stops.map((item, i) =>
        i === index ? { ...item, ...change } : item,
      );
    });
  return (
    <>
      {draft.map((stop, index) => (
        <div key={index}>
          <label>
            {t.tabPosition}
            {commitPositions ? (
              <CommitNumberInput
                label={`${prefix}${t.tabPosition} ${index + 1}`}
                min={0}
                max={1584}
                step={0.05}
                value={stop.position}
                accept={(position) =>
                  Number.isInteger(position * 20) &&
                  !draft.some(
                    (other, i) => i !== index && other.position === position,
                  )
                }
                apply={(position) => update(index, { position })}
              />
            ) : (
              <input
                type="number"
                aria-label={`${prefix}${t.tabPosition} ${index + 1}`}
                required
                min={0}
                max={1584}
                step={0.05}
                value={Number.isFinite(stop.position) ? stop.position : ""}
                onChange={(event) =>
                  update(index, { position: event.currentTarget.valueAsNumber })
                }
              />
            )}
          </label>
          <label>
            {t.tabAlignment}
            <select
              aria-label={`${prefix}${t.tabAlignment} ${index + 1}`}
              value={stop.align}
              onChange={(event) => {
                const align = (
                  ["left", "center", "right", "decimal", "bar"] as const
                ).find((value) => value === event.currentTarget.value);
                if (align)
                  update(index, {
                    align,
                    ...(align === "bar" ? { leader: "none" } : {}),
                  });
              }}
            >
              <option value="left">{t.alignLeft}</option>
              <option value="center">{t.alignCenter}</option>
              <option value="right">{t.alignRight}</option>
              <option value="decimal">{t.tabDecimal}</option>
              <option value="bar">{t.tabBar}</option>
            </select>
          </label>
          <label>
            {t.tabLeader}
            <select
              aria-label={`${prefix}${t.tabLeader} ${index + 1}`}
              disabled={stop.align === "bar"}
              value={stop.leader ?? "none"}
              onChange={(event) => {
                const leader = (
                  [
                    "none",
                    "dot",
                    "hyphen",
                    "underscore",
                    "heavy",
                    "middleDot",
                  ] as const
                ).find((value) => value === event.currentTarget.value);
                if (leader) update(index, { leader });
              }}
            >
              <option value="none">{t.tabLeaderNone}</option>
              <option value="dot">{t.tabLeaderDot}</option>
              <option value="hyphen">{t.tabLeaderHyphen}</option>
              <option value="underscore">{t.tabLeaderUnderscore}</option>
              <option value="heavy">{t.tabLeaderHeavy}</option>
              <option value="middleDot">{t.tabLeaderMiddleDot}</option>
            </select>
          </label>
          <button
            type="button"
            aria-label={`${prefix}${t.removeTabStop} ${index + 1}`}
            onClick={() =>
              editStops((stops) =>
                stops[index] ? stops.filter((_, i) => i !== index) : stops,
              )
            }
          >
            <Icon name="trash" />
            {t.removeTabStop}
          </button>
        </div>
      ))}
      <button
        type="button"
        aria-label={`${prefix}${t.addTabStop}`}
        disabled={!allowAdd || !canAddStop(draft)}
        onClick={() =>
          editStops((stops) =>
            canAddStop(stops)
              ? [
                  ...stops,
                  {
                    position: Math.min(
                      1584,
                      Math.max(0, ...stops.map((stop) => stop.position)) + 36,
                    ),
                    align: "left",
                  },
                ]
              : stops,
          )
        }
      >
        <Icon name="plus" />
        {t.addTabStop}
      </button>
    </>
  );
}

function canAddStop(stops: TabStop[]): boolean {
  return (
    stops.length < tabStopCount &&
    stops.every(
      (stop) => Number.isFinite(stop.position) && stop.position < 1584,
    )
  );
}
