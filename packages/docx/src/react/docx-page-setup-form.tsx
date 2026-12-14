import type { DocumentPageSettings } from "../web/document-page.js";
import { checkPageSetup } from "../core/docx-sections.js";
import { useState } from "react";
import type { DocxPageSetup } from "../web/foundation.js";
import type { DocumentEditor } from "../web/editor.js";
import type { EditorController } from "./context.js";
import type { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import { DocxPageTypography } from "./docx-page-typography.js";

type Direction = NonNullable<DocxPageSetup["orientation"]>;
const direction = (page: DocxPageSetup): Direction =>
  page.width === page.height
    ? (page.orientation ?? "portrait")
    : page.width > page.height
      ? "landscape"
      : "portrait";

function validDraft(page: DocxPageSetup): boolean {
  try {
    checkPageSetup(page);
    return true;
  } catch {
    return false;
  }
}

export function DocxPageSetupForm({
  settings,
  page,
  current,
  disabled,
  editor,
  controller,
  t,
}: {
  settings: DocumentPageSettings;
  page: DocxPageSetup;
  current: boolean;
  disabled: boolean;
  editor: DocumentEditor;
  controller: EditorController;
  t: ReturnType<typeof messages>;
}) {
  const [staged, setStaged] = useState<{
    base: DocxPageSetup;
    value: DocxPageSetup;
    orientation: Direction;
  }>();
  const [rotation, setRotation] = useState<{
    source: DocumentPageSettings;
    value: Direction;
    committedRevision?: number;
  }>();
  // An unrelated revision can leave these section settings unchanged.
  if (
    staged &&
    staged.base !== page &&
    JSON.stringify(staged.base) !== JSON.stringify(page)
  )
    setStaged(undefined);
  if (
    current &&
    rotation?.committedRevision !== undefined &&
    settings.revision >= rotation.committedRevision
  )
    setRotation(undefined);
  const draft = staged?.value ?? page;
  const orientation = rotation?.value ?? staged?.orientation ?? direction(page);
  const updating = !current || !!rotation;
  const dirty =
    staged &&
    (JSON.stringify(draft) !== JSON.stringify(page) ||
      staged.orientation !== direction(page));
  const canApply = dirty && !updating && validDraft(draft);
  const setDraft = (value: DocxPageSetup, nextOrientation = orientation) =>
    setStaged({ base: page, value, orientation: nextOrientation });
  const chooseOrientation = (value: Direction) => {
    if (dirty) {
      setDraft(draft, value);
      return;
    }
    if (!current && !rotation) return;
    const request = { source: rotation?.source ?? settings, value };
    setRotation(request);
    controller.run(async () => {
      try {
        await editor.pages.setPageOrientation(request.source, value);
        const committedRevision = editor.getSnapshot().revision;
        setRotation((latest) =>
          latest === request ? { ...request, committedRevision } : latest,
        );
      } catch (error) {
        setRotation((latest) => (latest === request ? undefined : latest));
        throw error;
      }
    });
  };
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        if (!canApply) return;
        controller.run(() =>
          editor.pages.setPageSetup({ ...draft, orientation }, settings),
        );
      }}
    >
      <fieldset disabled={disabled}>
        <label>
          {t.footnotesPosition}
          <select
            disabled={updating}
            aria-label={t.footnotesPosition}
            value={draft.footnotesAt}
            onChange={(event) =>
              setDraft({
                ...draft,
                footnotesAt:
                  event.currentTarget.value === "beneathText"
                    ? "beneathText"
                    : "pageBottom",
              })
            }
          >
            <option value="pageBottom">{t.footnotesPageBottom}</option>
            <option value="beneathText">{t.footnotesBeneathText}</option>
          </select>
        </label>
        <label>
          {t.sectionStartType}
          <select
            disabled={updating}
            aria-label={t.sectionStartType}
            value={draft.startType}
            onChange={(event) => {
              const value = event.currentTarget.value;
              setDraft({
                ...draft,
                startType:
                  value === "continuous" ||
                  value === "oddPage" ||
                  value === "evenPage"
                    ? value
                    : "nextPage",
              });
            }}
          >
            <option value="nextPage">{t.sectionBreakNext}</option>
            <option value="continuous">{t.sectionBreakContinuous}</option>
            <option value="oddPage">{t.sectionBreakOdd}</option>
            <option value="evenPage">{t.sectionBreakEven}</option>
          </select>
        </label>
        <label>
          {t.pageOrientation}
          <select
            aria-disabled={(!current && !rotation) || undefined}
            aria-label={t.pageOrientation}
            value={orientation}
            onChange={(event) => {
              chooseOrientation(
                event.currentTarget.value === "landscape"
                  ? "landscape"
                  : "portrait",
              );
            }}
          >
            <option value="portrait">{t.portrait}</option>
            <option value="landscape">{t.landscape}</option>
          </select>
        </label>
        <label>
          {t.marginPresets}
          <select
            disabled={updating}
            aria-label={t.marginPresets}
            value={
              draft.top === 72 &&
              draft.bottom === 72 &&
              draft.left === 72 &&
              draft.right === 72
                ? "72"
                : draft.top === 36 &&
                    draft.bottom === 36 &&
                    draft.left === 36 &&
                    draft.right === 36
                  ? "36"
                  : ""
            }
            onChange={(event) => {
              const margin = Number(event.currentTarget.value);
              setDraft({
                ...draft,
                top: margin,
                right: margin,
                bottom: margin,
                left: margin,
              });
            }}
          >
            <option value="" disabled>
              {t.customMargins}
            </option>
            <option value="72">{t.normalMargins}</option>
            <option value="36">{t.narrowMargins}</option>
          </select>
        </label>
        {(
          [
            ["width", t.pageWidth],
            ["height", t.pageHeight],
            ["top", t.pageTop],
            ["right", t.pageRight],
            ["bottom", t.pageBottom],
            ["left", t.pageLeft],
          ] as const
        ).map(([key, label]) => (
          <label key={key}>
            {label}
            <input
              disabled={updating}
              type="number"
              min={key === "width" || key === "height" ? 36 : 0}
              max={14400}
              step={0.05}
              required
              value={Number.isFinite(draft[key]) ? draft[key] : ""}
              onChange={(event) => {
                const value = {
                  ...draft,
                  [key]: event.currentTarget.valueAsNumber,
                };
                setDraft(
                  value,
                  key === "width" || key === "height"
                    ? direction(value)
                    : orientation,
                );
              }}
            />
          </label>
        ))}
        <DocxPageTypography
          page={draft}
          onChange={setDraft}
          disabled={updating}
          t={t}
        />
        <button type="submit" disabled={!canApply}>
          <Icon name="check" />
          {t.applyPageSetup}
        </button>
      </fieldset>
    </form>
  );
}
