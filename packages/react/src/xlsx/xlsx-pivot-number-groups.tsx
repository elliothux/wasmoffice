import type { Dispatch, SetStateAction } from "react";
import type { XlsxPivotNumberGroup } from "@wasmoffice/xlsx/web";
import type { UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

export function PivotNumberGroups({
  groups,
  setGroups,
  axes,
  state,
}: {
  groups: XlsxPivotNumberGroup[];
  setGroups: Dispatch<SetStateAction<XlsxPivotNumberGroup[]>>;
  axes: number[];
  state: UiSnapshot;
}) {
  const t = messages(state.locale);
  const update = (at: number, patch: Partial<XlsxPivotNumberGroup>) =>
    setGroups(
      groups.map((group, i) => (i === at ? { ...group, ...patch } : group)),
    );
  return (
    <>
      {groups.map((group, index) => (
        <fieldset key={index}>
          <legend>
            {t.pivotNumberGroup} {index + 1}
          </legend>
          <label>
            {t.pivotColumn}
            <input
              type="number"
              min={1}
              max={64}
              step={1}
              value={Number.isFinite(group.field) ? group.field + 1 : ""}
              onChange={(event) =>
                update(index, { field: event.currentTarget.valueAsNumber - 1 })
              }
            />
          </label>
          {(["start", "end", "interval"] as const).map((key) => (
            <div key={key}>
              {key !== "interval" && (
                <label>
                  <input
                    type="checkbox"
                    checked={group[key] === null}
                    onChange={(event) =>
                      update(index, {
                        [key]: event.currentTarget.checked
                          ? null
                          : key === "start"
                            ? 0
                            : 100,
                      })
                    }
                  />
                  {t[`pivotGroupAuto_${key}`]}
                </label>
              )}
              <label>
                {t[`pivotGroup_${key}`]}
                <input
                  type="number"
                  step="any"
                  disabled={group[key] === null}
                  value={Number.isFinite(group[key]) ? (group[key] ?? "") : ""}
                  onChange={(event) =>
                    update(index, { [key]: event.currentTarget.valueAsNumber })
                  }
                />
              </label>
            </div>
          ))}
          <button
            type="button"
            onClick={() => setGroups(groups.filter((_, i) => i !== index))}
          >
            <Icon name="trash" />
            {t.pivotRemoveNumberGroup}
          </button>
        </fieldset>
      ))}
      <button
        type="button"
        disabled={
          groups.length >= 16 ||
          !axes.some((field) => !groups.some((group) => group.field === field))
        }
        onClick={() => {
          const field = axes.find(
            (field) => !groups.some((group) => group.field === field),
          );
          if (field !== undefined)
            setGroups([...groups, { field, start: 0, end: 100, interval: 10 }]);
        }}
      >
        <Icon name="plus" />
        {t.pivotAddNumberGroup}
      </button>
    </>
  );
}
