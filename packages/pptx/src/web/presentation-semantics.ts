import type { PresentationEditor } from "./presentation-editor.js";
import { pptxReason } from "./presentation-messages.js";
import type { PptxObject, PptxQuery } from "../core/pptx.js";
import { viewOnlyReason } from "@open-document/web-core/view-mode";
import { focusedElement } from "@open-document/web-core/editor-state";
import { ThumbnailRevisions } from "@open-document/web-core/thumbnail-revisions";

const thumbnailVersions = new WeakMap<object, ThumbnailRevisions>();
const localSlideEdits = new WeakSet<PptxQuery>();

export function trackSlideEdit(
  editor: object,
  before: PptxQuery,
  next: PptxQuery,
): PptxQuery {
  if (
    next.revision !== before.revision &&
    next.slide === before.slide &&
    before.editView.kind === "slide" &&
    next.editView.kind === "slide"
  ) {
    const versions = thumbnailVersions.get(editor) ?? new ThumbnailRevisions();
    versions.update(before.revision, next.revision, [next.slide]);
    thumbnailVersions.set(editor, versions);
    localSlideEdits.add(next);
  }
  return next;
}

export function isLocalSlideEdit(state: PptxQuery): boolean {
  return localSlideEdits.has(state);
}

export function presentationThumbnailVersion(
  editor: object,
  slide: string,
  revision: number,
): number {
  return thumbnailVersions.get(editor)?.version(slide, revision) ?? revision;
}

export function presentationSnapshot(
  state: PptxQuery,
  locale = "en-US",
  diagnostics: readonly string[] = [],
  error = "",
) {
  return {
    revision: state.revision,
    contentRevision: state.contentRevision,
    canUndo: state.canUndo,
    canRedo: state.canRedo,
    page: state.slides.findIndex((slide) => slide.id === state.editView.slide),
    pageCount: state.slides.length,
    selection: state.selection.object,
    readOnlyReason: pptxReason(locale, state.readOnlyReason),
    error: pptxReason(locale, error),
    diagnostics:
      locale === "zh-CN"
        ? diagnostics.map((reason) => pptxReason(locale, reason))
        : diagnostics,
    data: state,
  };
}

export function objectSelectionReason(object: PptxObject): string {
  if (
    object.readOnlyReason === "Group members are read-only" &&
    (!object.transformReason || !object.textReadOnlyReason)
  )
    return "";
  return object.readOnlyReason;
}

export function updatePresentationObjects(
  editor: Pick<PresentationEditor, "objectList" | "select" | "editObjects">,
  input: HTMLTextAreaElement,
  state: PptxQuery,
  signal: AbortSignal,
  readOnly: boolean,
  fail: (error: unknown) => void,
): void {
  const list = editor.objectList;
  const zh = list.lang === "zh-CN";
  const textMode = state.selection.mode === "text";
  const name = state.objects.find(
    (object) => object.id === state.selection.object,
  )?.name;
  list.setAttribute("aria-label", zh ? "幻灯片对象" : "Slide objects");
  input.setAttribute(
    "aria-label",
    zh
      ? `${textMode ? "文字" : "对象"}输入：${name || "幻灯片"}`
      : `${textMode ? "Text" : "Object"} input: ${name || "slide"}`,
  );
  const table = state.table;
  if (
    table &&
    (table.firstRow !== table.lastRow || table.firstColumn !== table.lastColumn)
  )
    input.setAttribute(
      "aria-description",
      zh
        ? `已选择第 ${table.firstRow + 1} 行第 ${table.firstColumn + 1} 列至第 ${table.lastRow + 1} 行第 ${table.lastColumn + 1} 列的单元格。`
        : `Selected cells: row ${table.firstRow + 1} column ${table.firstColumn + 1} to row ${table.lastRow + 1} column ${table.lastColumn + 1}.`,
    );
  else input.removeAttribute("aria-description");
  const focused = focusedElement(list);
  const active =
    focused instanceof HTMLButtonElement && list.contains(focused)
      ? focused.dataset
      : undefined;
  const byId = new Map(state.objects.map((object) => [object.id, object]));
  const expanded = new Set<string>();
  const focusedParent =
    active?.visibility && byId.get(active.visibility)?.parent;
  const expandFrom = focusedParent
    ? [...state.selection.objects, focusedParent]
    : state.selection.objects;
  for (const id of expandFrom) {
    let object = byId.get(id);
    while (object) {
      expanded.add(object.id);
      object = byId.get(object.parent);
    }
  }
  const items = (parent: string): HTMLLIElement[] =>
    state.objects
      .filter((object) => object.parent === parent)
      .map((object) => {
        const item = document.createElement("li"),
          button = document.createElement("button");
        item.className = "od-pptx-object-row";
        button.type = "button";
        button.dataset.object = object.id;
        const textMember = !!object.parent && !object.textReadOnlyReason;
        const objectMode =
          state.selection.mode === "object" &&
          byId.get(state.selection.object)?.parent === object.parent;
        button.disabled = object.hidden;
        const reason = object.hidden
          ? "This object is hidden"
          : objectSelectionReason(object);
        const kind = pptxReason(list.lang, object.kind);
        button.textContent = `${object.name || kind}: ${object.text || kind}${reason ? ` (${pptxReason(list.lang, reason)})` : ""}`;
        button.setAttribute(
          "aria-pressed",
          String(state.selection.objects.includes(object.id)),
        );
        button.addEventListener(
          "click",
          (event) =>
            void editor
              .select(
                object.id,
                textMember && !objectMode ? "text" : "object",
                0,
                0,
                (!textMember || objectMode) && event.shiftKey,
                { focusCanvas: false },
              )
              .catch(fail),
          { signal },
        );
        button.addEventListener(
          "keydown",
          (event) => {
            if (event.key === "Enter") {
              event.preventDefault();
              void editor
                .select(
                  object.id,
                  object.textReadOnlyReason ? "object" : "text",
                  0,
                  0,
                  !!object.textReadOnlyReason && event.shiftKey,
                )
                .catch(fail);
            }
          },
          { signal },
        );
        const visibility = document.createElement("button");
        visibility.type = "button";
        visibility.dataset.visibility = object.id;
        const action = pptxReason(list.lang, object.hidden ? "Show" : "Hide");
        visibility.textContent = action;
        const label = `${action} ${object.name || kind}`;
        visibility.setAttribute("aria-label", label);
        const visibilityReason = readOnly
          ? viewOnlyReason
          : object.visibilityReason;
        visibility.disabled = !!visibilityReason;
        visibility.title = pptxReason(list.lang, visibilityReason) || label;
        visibility.addEventListener(
          "click",
          () => {
            void editor
              .editObjects({
                action: "visibility",
                slide: state.slide,
                object: object.id,
                hidden: !object.hidden,
              })
              .catch(fail);
          },
          { signal },
        );
        item.append(button, visibility);
        if (object.kind === "group") {
          button.setAttribute("aria-expanded", String(expanded.has(object.id)));
          if (expanded.has(object.id)) {
            const members = document.createElement("ol");
            members.setAttribute(
              "aria-label",
              object.name || (zh ? pptxReason(list.lang, "group") : "Group"),
            );
            members.append(...items(object.id));
            item.append(members);
          }
        }
        return item;
      });
  list.replaceChildren(...items(""));
  if (active)
    for (const button of list.querySelectorAll("button"))
      if (
        (active.object && button.dataset.object === active.object) ||
        (active.visibility && button.dataset.visibility === active.visibility)
      )
        button.focus({ preventScroll: true });
}
