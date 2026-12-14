import type { PresentationEditor } from "./presentation-editor.js";
import { pptxReason } from "./presentation-messages.js";
import type { PptxObject, PptxPoint, PptxQuery } from "../core/pptx.js";
import { viewOnlyReason } from "@wasmoffice/web-core/view-mode";
import { focusedElement } from "@wasmoffice/web-core/editor-state";
import { ThumbnailRevisions } from "@wasmoffice/web-core/thumbnail-revisions";
import {
  orderSemanticChildren,
  setSemanticAttribute,
  setSemanticText,
  VirtualizedA11yProjector,
} from "@wasmoffice/web-core/a11y-projector";

const thumbnailVersions = new WeakMap<object, ThumbnailRevisions>();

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
  }
  return next;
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
  pictureOffset?: PptxPoint,
) {
  const frame = state.transformFrame;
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
    data:
      pictureOffset && frame
        ? {
            ...state,
            transformFrame: {
              ...frame,
              x: frame.x + pictureOffset.x,
              y: frame.y + pictureOffset.y,
            },
          }
        : state,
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

function updatePresentationInput(
  input: HTMLTextAreaElement,
  locale: string,
  state: PptxQuery,
): void {
  const zh = locale === "zh-CN";
  const textMode = state.selection.mode === "text";
  const name = state.objects.find(
    (object) => object.id === state.selection.object,
  )?.name;
  setSemanticAttribute(
    input,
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
    setSemanticAttribute(
      input,
      "aria-description",
      zh
        ? `已选择第 ${table.firstRow + 1} 行第 ${table.firstColumn + 1} 列至第 ${table.lastRow + 1} 行第 ${table.lastColumn + 1} 列的单元格。`
        : `Selected cells: row ${table.firstRow + 1} column ${table.firstColumn + 1} to row ${table.lastRow + 1} column ${table.lastColumn + 1}.`,
    );
  else setSemanticAttribute(input, "aria-description", undefined);
}

interface ObjectRow {
  item: HTMLLIElement;
  button: HTMLButtonElement;
  visibility: HTMLButtonElement;
  members: HTMLOListElement | undefined;
}

export class PresentationSemantics {
  private readonly rows = new Map<string, ObjectRow>();
  private readonly projector: VirtualizedA11yProjector<{
    state: PptxQuery;
    readOnly: boolean;
  }>;
  private objects = new Map<string, PptxObject>();
  private state: PptxQuery | undefined;

  constructor(
    private readonly list: HTMLOListElement,
    private readonly input: HTMLTextAreaElement,
    private readonly editor: Pick<PresentationEditor, "select" | "editObjects">,
    signal: AbortSignal,
    private readonly fail: (error: unknown) => void,
  ) {
    this.projector = new VirtualizedA11yProjector(list, ({ state, readOnly }) =>
      this.project(state, readOnly),
    );
    list.addEventListener("focusin", this.flush, { signal });
    list.addEventListener("click", this.activate, { signal });
    list.addEventListener("keydown", this.activate, { signal });
  }

  schedule(state: PptxQuery, readOnly: boolean): void {
    updatePresentationInput(this.input, this.list.lang, state);
    this.projector.schedule({ state, readOnly });
  }

  readonly flush = (): void => this.projector.flush();

  dispose(): void {
    this.projector.dispose();
  }

  private readonly activate = (event: MouseEvent | KeyboardEvent): void => {
    const button = event.target;
    if (!(button instanceof HTMLButtonElement)) return;
    this.flush();
    const state = this.state;
    const { object: id, visibility } = button.dataset;
    const object = this.objects.get(id ?? visibility ?? "");
    if (!state || !object || button.disabled) return;
    if (event instanceof KeyboardEvent) {
      if (event.key !== "Enter" || !id) return;
      event.preventDefault();
      void this.editor
        .select(
          id,
          object.textReadOnlyReason ? "object" : "text",
          0,
          0,
          !!object.textReadOnlyReason && event.shiftKey,
        )
        .catch(this.fail);
    } else if (visibility) {
      void this.editor
        .editObjects({
          action: "visibility",
          slide: state.slide,
          object: visibility,
          hidden: !object.hidden,
        })
        .catch(this.fail);
    } else {
      const textMember = !!object.parent && !object.textReadOnlyReason;
      const objectMode =
        state.selection.mode === "object" &&
        this.objects.get(state.selection.object)?.parent === object.parent;
      const text = textMember && !objectMode;
      void this.editor
        .select(
          object.id,
          text ? "text" : "object",
          0,
          0,
          !text && event.shiftKey,
          { focusCanvas: false },
        )
        .catch(this.fail);
    }
  };

  private project(state: PptxQuery, readOnly: boolean): void {
    const { list } = this;
    const locale = list.lang;
    this.state = state;
    setSemanticAttribute(
      list,
      "aria-label",
      locale === "zh-CN" ? "幻灯片对象" : "Slide objects",
    );
    this.objects = new Map(state.objects.map((object) => [object.id, object]));
    const children = new Map<string, PptxObject[]>();
    for (const object of state.objects) {
      const siblings = children.get(object.parent);
      if (siblings) siblings.push(object);
      else children.set(object.parent, [object]);
    }
    const active = focusedElement(list);
    const focus =
      active instanceof HTMLButtonElement && list.contains(active)
        ? active
        : undefined;
    const selected = new Set(state.selection.objects);
    const expanded = new Set<string>();
    const focusId = focus?.dataset.visibility;
    const focusedParent = focusId && this.objects.get(focusId)?.parent;
    for (const id of focusedParent ? [...selected, focusedParent] : selected) {
      let object = this.objects.get(id);
      while (object && !expanded.has(object.id)) {
        expanded.add(object.id);
        object = this.objects.get(object.parent);
      }
    }
    for (const [id, row] of this.rows) {
      if (this.objects.has(id)) continue;
      row.item.remove();
      this.rows.delete(id);
    }
    const render = (parent: HTMLOListElement, id: string) => {
      const items = [];
      for (const object of children.get(id) ?? []) {
        const row = this.rows.get(object.id) ?? this.createRow(object.id);
        const name = object.name || pptxReason(locale, object.kind);
        const kind = pptxReason(locale, object.kind);
        const reason = object.hidden
          ? "This object is hidden"
          : objectSelectionReason(object);
        row.button.disabled = object.hidden;
        setSemanticText(
          row.button,
          `${name}: ${object.text || kind}${reason ? ` (${pptxReason(locale, reason)})` : ""}`,
        );
        setSemanticAttribute(
          row.button,
          "aria-pressed",
          String(selected.has(object.id)),
        );
        const action = pptxReason(locale, object.hidden ? "Show" : "Hide");
        const label = `${action} ${name}`;
        const visibilityReason = readOnly
          ? viewOnlyReason
          : object.visibilityReason;
        row.visibility.disabled = !!visibilityReason;
        setSemanticText(row.visibility, action);
        setSemanticAttribute(row.visibility, "aria-label", label);
        setSemanticAttribute(
          row.visibility,
          "title",
          pptxReason(locale, visibilityReason) || label,
        );
        const group = object.kind === "group";
        const open = group && expanded.has(object.id);
        setSemanticAttribute(
          row.button,
          "aria-expanded",
          group ? String(open) : undefined,
        );
        if (open) {
          const members = (row.members ??=
            list.ownerDocument.createElement("ol"));
          setSemanticAttribute(
            members,
            "aria-label",
            object.name || (locale === "zh-CN" ? kind : "Group"),
          );
          render(members, object.id);
          if (members.parentElement !== row.item) row.item.append(members);
        } else row.members?.remove();
        items.push(row.item);
      }
      orderSemanticChildren(parent, items);
    };
    render(list, "");
    // Reparenting can blur a focused button even when its identity survives.
    if (focus && list.contains(focus) && active !== focusedElement(list))
      focus.focus({ preventScroll: true });
  }

  private createRow(id: string): ObjectRow {
    const document = this.list.ownerDocument;
    const item = document.createElement("li");
    const button = document.createElement("button");
    const visibility = document.createElement("button");
    item.className = "wasmoffice-pptx-object-row";
    button.type = visibility.type = "button";
    button.dataset.object = id;
    visibility.dataset.visibility = id;
    item.append(button, visibility);
    const row = { item, button, visibility, members: undefined };
    this.rows.set(id, row);
    return row;
  }
}
