import type { messages } from "@wasmoffice/ui/messages";
import type { DocxPageSetup } from "../core/docx-sections.js";

export function DocxPageTypography({
  page,
  onChange,
  disabled,
  t,
}: {
  page: DocxPageSetup;
  onChange: (page: DocxPageSetup) => void;
  disabled: boolean;
  t: ReturnType<typeof messages>;
}) {
  const numbering = page.lineNumbering;
  const grid = page.documentGrid;
  return (
    <>
      <label>
        <input
          type="checkbox"
          disabled={disabled}
          checked={!!numbering}
          onChange={(event) =>
            onChange({
              ...page,
              lineNumbering: event.currentTarget.checked
                ? { start: 0, countBy: 1, distance: null, restart: "newPage" }
                : null,
            })
          }
        />
        {t.sectionLineNumbering}
      </label>
      {numbering && (
        <>
          <label>
            {t.lineNumberRestart}
            <select
              disabled={disabled}
              value={numbering.restart}
              onChange={(event) => {
                const value = event.currentTarget.value;
                onChange({
                  ...page,
                  lineNumbering: {
                    ...numbering,
                    restart:
                      value === "newSection" || value === "continuous"
                        ? value
                        : "newPage",
                  },
                });
              }}
            >
              <option value="newPage">{t.lineNumberNewPage}</option>
              <option value="newSection">{t.lineNumberNewSection}</option>
              <option value="continuous">{t.sectionBreakContinuous}</option>
            </select>
          </label>
          <label>
            {t.lineNumberStart}
            <input
              type="number"
              min={1}
              required
              disabled={disabled}
              value={
                Number.isFinite(numbering.start) ? numbering.start + 1 : ""
              }
              onChange={(event) =>
                onChange({
                  ...page,
                  lineNumbering: {
                    ...numbering,
                    start: event.currentTarget.valueAsNumber - 1,
                  },
                })
              }
            />
          </label>
          <label>
            {t.lineNumberInterval}
            <input
              type="number"
              min={1}
              required
              disabled={disabled}
              value={
                Number.isFinite(numbering.countBy) ? numbering.countBy : ""
              }
              onChange={(event) =>
                onChange({
                  ...page,
                  lineNumbering: {
                    ...numbering,
                    countBy: event.currentTarget.valueAsNumber,
                  },
                })
              }
            />
          </label>
          <label>
            {t.lineNumberDistance}
            <input
              type="number"
              min={0}
              max={1584}
              step={0.05}
              disabled={disabled}
              value={numbering.distance ?? ""}
              onChange={(event) => {
                const distance = event.currentTarget.valueAsNumber;
                onChange({
                  ...page,
                  lineNumbering: {
                    ...numbering,
                    distance: Number.isFinite(distance) ? distance : null,
                  },
                });
              }}
            />
          </label>
        </>
      )}
      <label>
        {t.documentGrid}
        <select
          disabled={disabled}
          value={grid?.kind ?? "default"}
          onChange={(event) => {
            const kind = event.currentTarget.value;
            onChange({
              ...page,
              documentGrid:
                kind === "lines" ||
                kind === "linesAndChars" ||
                kind === "snapToChars"
                  ? {
                      kind,
                      linePitch: grid?.linePitch || 360,
                      charSpace: grid?.charSpace ?? null,
                    }
                  : null,
            });
          }}
        >
          <option value="default">{t.documentGridNone}</option>
          <option value="lines">{t.documentGridLines}</option>
          <option value="linesAndChars">{t.documentGridCharacters}</option>
          <option value="snapToChars">{t.documentGridAllScripts}</option>
        </select>
      </label>
      {grid && grid.kind !== "default" && (
        <label>
          {t.documentGridPitch}
          <input
            type="number"
            min={0.05}
            max={1584}
            step={0.05}
            disabled={disabled}
            required
            value={
              Number.isFinite(grid.linePitch) ? Number(grid.linePitch) / 20 : ""
            }
            onChange={(event) =>
              onChange({
                ...page,
                documentGrid: {
                  ...grid,
                  linePitch: event.currentTarget.valueAsNumber * 20,
                },
              })
            }
          />
        </label>
      )}
    </>
  );
}
