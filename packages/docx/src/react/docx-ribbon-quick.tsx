import { useEffect, useMemo, useState } from "react";
import type { PanelProps } from "./context.js";
import type { DocumentEditor } from "../web/editor.js";
import type { DocxTracking } from "../web/foundation.js";
import { Command, Group } from "@wasmoffice/ui/controls";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import { RibbonMenu } from "@wasmoffice/ui/ribbon";
import type { DocxReviewView } from "../core/docx-command-review.js";

const marginPresets = [
  { key: "normalMargins", top: 72, bottom: 72, left: 72, right: 72 },
  { key: "narrowMargins", top: 36, bottom: 36, left: 36, right: 36 },
  { key: "moderateMargins", top: 72, bottom: 72, left: 54, right: 54 },
  { key: "wideMargins", top: 72, bottom: 72, left: 144, right: 144 },
] as const;

export function DocxLayoutQuick({
  controller,
  state,
  file,
  disabled,
  portal,
}: PanelProps & { portal: HTMLElement }) {
  const t = messages(state.locale);
  const editor = file.editor;
  const applyOrientation = (orientation: "portrait" | "landscape") =>
    controller.run(async () => {
      const settings = await editor.pages.pageSetup(0);
      await editor.pages.setPageOrientation(settings, orientation);
    });
  const applyMargins = (margins: {
    top: number;
    bottom: number;
    left: number;
    right: number;
  }) =>
    controller.run(async () => {
      const settings = await editor.pages.pageSetup(0);
      if (!settings.page) return;
      await editor.pages.setPageSetup(
        { ...settings.page, ...margins },
        settings,
      );
    });
  const applyColumns = (count: number) =>
    controller.run(() =>
      editor.pages.setPageColumns(
        0,
        count <= 1
          ? { count: 1, gap: 36, separator: false, custom: [] }
          : { count, gap: 36, separator: false, custom: [] },
      ),
    );
  return (
    <Group label={t.pageSetup}>
      <RibbonMenu
        label={t.pageOrientation}
        portal={portal}
        className="wasmoffice-command"
        disabled={disabled}
        actions={[
          {
            label: t.portrait,
            icon: "page-margins",
            run: () => applyOrientation("portrait"),
          },
          {
            label: t.landscape,
            icon: "page-margins",
            run: () => applyOrientation("landscape"),
          },
        ]}
      >
        <Icon name="page-margins" />
        <span>{t.pageOrientation}</span>
        <Icon name="chevron-down" />
      </RibbonMenu>
      <RibbonMenu
        label={t.marginPresets}
        portal={portal}
        className="wasmoffice-command"
        disabled={disabled}
        actions={marginPresets.map((preset) => ({
          label: t[preset.key],
          icon: "page-margins",
          run: () => applyMargins(preset),
        }))}
      >
        <Icon name="page-margins" />
        <span>{t.marginPresets}</span>
        <Icon name="chevron-down" />
      </RibbonMenu>
      <RibbonMenu
        label={t.pageColumns}
        portal={portal}
        className="wasmoffice-command"
        disabled={disabled}
        actions={[
          {
            label: t.columnsOne,
            icon: "columns-2",
            run: () => applyColumns(1),
          },
          {
            label: t.columnsTwo,
            icon: "columns-2",
            run: () => applyColumns(2),
          },
          {
            label: t.columnsThree,
            icon: "columns-2",
            run: () => applyColumns(3),
          },
        ]}
      >
        <Icon name="columns-2" />
        <span>{t.pageColumns}</span>
        <Icon name="chevron-down" />
      </RibbonMenu>
    </Group>
  );
}

export function DocxReviewQuick({
  controller,
  state,
  file,
  disabled,
  workspace,
}: PanelProps) {
  const t = messages(state.locale);
  const editor = file.editor;
  const [tracking, setTracking] = useState<DocxTracking>();
  const [view, setView] = useState<DocxReviewView>("allMarkup");
  const documentId = state.document?.documentId;
  useEffect(() => {
    let active = true;
    void editor.review
      .tracking()
      .then((value) => {
        if (active) setTracking(value);
      })
      .catch(() => {});
    void editor.review
      .view()
      .then((value) => {
        if (active) setView(value);
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [editor, documentId]);
  const toggleTracking = () =>
    controller.run(async () => {
      const current = tracking ?? (await editor.review.tracking());
      const author = current.author.trim() || "Reviewer";
      await editor.review.setTracking(current.enabled ? null : author);
      setTracking(await editor.review.tracking());
    });
  return (
    <Group label={t.reviewTab}>
      <Command
        label={t.commentAdd}
        icon="comment-count"
        disabled={disabled}
        action={() => workspace?.showTask("review")}
      />
      <Command
        label={t.trackChangesToggle}
        icon="pen"
        disabled={disabled || !!tracking?.reason}
        pressed={tracking?.enabled ?? false}
        action={toggleTracking}
      />
      <label>
        {t.docxReviewView}
        <select
          value={view}
          disabled={disabled}
          onChange={(event) => {
            const mode = event.currentTarget.value;
            if (
              mode === "allMarkup" ||
              mode === "simpleMarkup" ||
              mode === "noMarkup" ||
              mode === "original"
            ) {
              controller.run(async () => {
                await editor.review.setView(mode);
                setView(mode);
              });
            }
          }}
        >
          <option value="allMarkup">{t.docxReviewAllMarkup}</option>
          <option value="simpleMarkup">{t.docxReviewSimpleMarkup}</option>
          <option value="noMarkup">{t.docxReviewNoMarkup}</option>
          <option value="original">{t.docxReviewOriginal}</option>
        </select>
      </label>
    </Group>
  );
}

export function DocxPageJump({ state, file }: PanelProps) {
  const t = messages(state.locale);
  const snapshot = file.editor.getSnapshot();
  const pageCount = Math.max(1, snapshot.pageCount);
  const current = String(snapshot.page + 1);
  const [draft, setDraft] = useState(current);
  useEffect(() => setDraft(current), [current]);
  const jump = () => {
    const parsed = Number.parseInt(draft, 10);
    if (!Number.isFinite(parsed)) {
      setDraft(current);
      return;
    }
    const target = Math.min(pageCount, Math.max(1, parsed));
    setDraft(String(target));
    if (target - 1 !== snapshot.page)
      void file.editor.goToPage(target - 1, "top");
  };
  return (
    <Group label={t.goToPage}>
      <form
        className="wasmoffice-page-jump"
        onSubmit={(event) => {
          event.preventDefault();
          jump();
        }}
      >
        <label className="wasmoffice-page-jump">
          <span>{t.goToPage}</span>
          <input
            type="number"
            aria-label={t.goToPage}
            min={1}
            max={pageCount}
            step={1}
            disabled={pageCount <= 1 || state.loading}
            value={draft}
            onChange={(event) => setDraft(event.currentTarget.value)}
            onBlur={jump}
          />
          <span>/ {pageCount}</span>
        </label>
      </form>
    </Group>
  );
}

const cjkPattern = /[\u3400-\u9fff\uf900-\ufaff\u3040-\u30ff\uac00-\ud7af]/g;
const latinWordPattern = /[A-Za-z0-9]+(?:['’.-][A-Za-z0-9]+)*/g;

function countEditorWords(editor: DocumentEditor): {
  words: number;
  chars: number;
} {
  let words = 0;
  let chars = 0;
  for (const page of editor.layout.semantics) {
    for (const line of page.lines) {
      if (line.container < 0) continue;
      const text = line.text;
      if (!text) continue;
      const trimmed = text.replace(/\s+/g, "");
      chars += trimmed.length;
      const cjk = text.match(cjkPattern);
      if (cjk) words += cjk.length;
      const latin = text.replace(cjkPattern, " ").match(latinWordPattern);
      if (latin) words += latin.length;
    }
  }
  return { words, chars };
}

export function DocxStatusWordCount({ state, file, workspace }: PanelProps) {
  const t = messages(state.locale);
  const snapshot = file.editor.getSnapshot();
  const counts = useMemo(
    () => countEditorWords(file.editor),
    // Recompute only when document or committed revision changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [file.editor, snapshot.documentId, snapshot.revision, snapshot.pageCount],
  );
  const label = t.statusWordCount
    .replace("{words}", String(counts.words))
    .replace("{chars}", String(counts.chars));
  return (
    <button
      type="button"
      className="wasmoffice-status-wordcount"
      title={t.documentOverview}
      aria-label={label}
      disabled={state.loading || state.mode === "view"}
      onClick={() => workspace?.showTask("references")}
    >
      {label}
    </button>
  );
}
