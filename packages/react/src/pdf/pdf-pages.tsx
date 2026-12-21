import { CatalogButton, useCatalogLocked } from "@wasmoffice/ui/catalog-button";
import { useCallback, useLayoutEffect, useMemo, useState } from "react";
import { EditorStore } from "@wasmoffice/web-core/editor-store";
import { equalProjection } from "@wasmoffice/ui/editor-slices";
import { identity, useEditorSlice } from "@wasmoffice/ui/use-editor-slice";
import { Command, Group } from "@wasmoffice/ui/controls";
import { messages } from "@wasmoffice/ui/messages";
import { downloadBytes } from "@wasmoffice/web-core/download";
import type { PdfNavigation, PdfDestination } from "@wasmoffice/pdf/core";
import { CachedThumbnail, useThumbnails } from "@wasmoffice/ui/thumbnails";
import { pdfReason } from "./pdf-messages.js";
import { PageArrangeControls } from "./page-arrange.js";
import type { PanelProps } from "./context.js";
import { Icon } from "@wasmoffice/ui/icons";
import { toggleSidebar, useSidebarCollapsed } from "./pdf-view-controls.js";

export function PageTools(props: PanelProps) {
  const { controller, state, file, disabled } = props;
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const editor = file.editor;
  const { query, property } = editor.getSnapshot().data;
  const [selected, setSelected] = useState<Set<string>>(() => new Set());
  useLayoutEffect(() => {
    const present = new Set(query.pages.map((page) => page.id));
    setSelected((before) => {
      const remaining = new Set([...before].filter((id) => present.has(id)));
      return remaining.size === before.size ? before : remaining;
    });
  }, [query.pages]);
  if (property.startsWith("pageGeometry:")) return null;
  const pages = query.pages
    .filter((page) => selected.has(page.id))
    .map((page) => page.id);
  const targets = pages.length ? pages : [query.page];
  const blocked = disabled || !!state.document?.draft;
  const orderBlocked = blocked || !!query.pageOrderReason;
  return (
    <>
      {query.pageOrderReason && (
        <p role="status">{pdfReason(state.locale, query.pageOrderReason)}</p>
      )}
      <fieldset className="wasmoffice-pdf-pages">
        <legend>
          <Icon name="file-stack" />
          {zh ? "选择页面" : "Select pages"}
        </legend>
        <div className="wasmoffice-pdf-page-options">
          {query.pages.map((page, index) => (
            <label key={page.id}>
              <input
                type="checkbox"
                checked={selected.has(page.id)}
                disabled={blocked}
                onChange={(event) => {
                  const checked = event.currentTarget.checked;
                  setSelected((before) => {
                    const next = new Set(before);
                    if (checked) next.add(page.id);
                    else next.delete(page.id);
                    return next;
                  });
                }}
              />
              {zh ? `第 ${index + 1} 页` : `Page ${index + 1}`}
            </label>
          ))}
        </div>
        <p role="status">
          {pages.length
            ? zh
              ? `已选 ${pages.length} 页`
              : `${pages.length} selected`
            : zh
              ? "操作当前页"
              : "Actions use the current page"}
        </p>
        {pages.length > 0 && (
          <button
            type="button"
            disabled={blocked}
            onClick={(event) => {
              const firstSelected = event.currentTarget
                .closest("fieldset")
                ?.querySelector<HTMLInputElement>("input:checked");
              firstSelected?.focus();
              setSelected(new Set());
            }}
          >
            {zh ? "清除页选区" : "Clear page selection"}
          </button>
        )}
      </fieldset>
      <Group label={t.pdfManagePages}>
        <Command
          label={t.earlier}
          disabled={orderBlocked || targets.includes(query.pages[0]!.id)}
          action={() =>
            controller.run(() => editor.operations.movePage(-1, targets))
          }
        />
        <Command
          label={t.later}
          disabled={orderBlocked || targets.includes(query.pages.at(-1)!.id)}
          action={() =>
            controller.run(() => editor.operations.movePage(1, targets))
          }
        />
        <Command
          label={t.rotate}
          disabled={blocked}
          action={() =>
            controller.run(() => editor.operations.rotate(90, targets))
          }
        />
        <Command
          label={zh ? "提取页面" : "Extract pages"}
          icon="download"
          disabled={blocked}
          action={() =>
            controller.run(async () => {
              const output = await editor.operations.extractPages(targets);
              downloadBytes(output.bytes, "application/pdf", "pages.pdf");
            })
          }
        />
        <button
          type="button"
          className="wasmoffice-command"
          title={t.deleteHint}
          disabled={orderBlocked || targets.length >= query.pages.length}
          onClick={() =>
            controller.run(() => editor.operations.deletePage(targets))
          }
        >
          {zh ? "删除页面" : "Delete pages"}
        </button>
      </Group>
      <details>
        <summary>
          {zh ? "插入、替换和拆分" : "Insert, replace and split"}
        </summary>
        <Group label={zh ? "插入、替换和拆分" : "Insert, replace and split"}>
          <Command
            label={
              state.locale === "zh-CN" ? "插入空白页" : "Insert blank page"
            }
            icon="plus"
            disabled={orderBlocked}
            action={() =>
              controller.run(() => editor.operations.insertBlankPage())
            }
          />
          {[false, true].map((replace) => (
            <label key={String(replace)} className="wasmoffice-command">
              <Icon name="upload" />
              {state.locale === "zh-CN"
                ? replace
                  ? "替换当前页"
                  : "插入 PDF"
                : replace
                  ? "Replace current page"
                  : "Insert PDF"}
              <input
                type="file"
                accept=".pdf"
                disabled={orderBlocked}
                onChange={(event) => {
                  const input = event.currentTarget;
                  const source = input.files?.[0];
                  input.value = "";
                  if (source)
                    controller.run(async () => {
                      if (source.size > editor.inputLimits.importBytes)
                        throw new Error("PDF import exceeds budget");
                      const bytes = new Uint8Array(await source.arrayBuffer());
                      if (replace) await editor.operations.replacePage(bytes);
                      else await editor.operations.insertPages(bytes);
                    });
                }}
              />
            </label>
          ))}
          <Command
            label={
              state.locale === "zh-CN"
                ? "逐页拆分文件"
                : "Split into page files"
            }
            icon="columns-2"
            disabled={disabled || !!state.document?.draft}
            action={() =>
              controller.run(async () => {
                const files = await editor.operations.splitFiles();
                for (const file of files) {
                  downloadBytes(
                    file.output.bytes,
                    "application/pdf",
                    file.name,
                  );
                  editor.markDownloaded(file.output);
                }
              })
            }
          />
        </Group>
      </details>
      <details>
        <summary>
          {zh ? "当前页尺寸和拼拆" : "Current page size and arrangement"}
        </summary>
        <Group label={zh ? "当前页尺寸" : "Current page size"}>
          {(["crop", "resize", "scale"] as const).map((action, index) => (
            <Command
              key={action}
              label={
                (state.locale === "zh-CN"
                  ? ["裁剪页面", "调整纸张尺寸", "缩放页面内容"]
                  : ["Crop page", "Resize paper", "Scale page content"])[index]!
              }
              icon="crop"
              disabled={disabled || !!state.document?.draft}
              action={() =>
                controller.run(() => editor.beginPageGeometry(action))
              }
            />
          ))}
        </Group>
        <PageArrangeControls {...props} />
      </details>
    </>
  );
}

export function PageList({ controller, state, file, disabled }: PanelProps) {
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const { editor } = file;
  const collapsed = useSidebarCollapsed(editor);
  const { pages } = editor.snapshot;
  const loadThumbnail = useCallback(
    (page: string, revision: number, signal: AbortSignal) =>
      editor.thumbnail(page, revision, signal),
    [editor],
  );
  const readThumbnails = useCallback(() => {
    const { pages, page, revision } = editor.snapshot;
    const snapshot = editor.getSnapshot();
    return {
      keys: pages.map(({ id }) => id),
      active: page,
      revision,
      paused:
        controller.store.get("interactionLock").disabled ||
        snapshot.draft ||
        snapshot.recoveryNeeded,
      version: editor.thumbnailVersion,
    };
  }, [controller, editor]);
  const thumbnails = useThumbnails(
    loadThumbnail,
    controller.subscribe,
    readThumbnails,
  );
  const navigation = useSidebarNavigation(controller, editor);
  if (file.format !== "pdf") return null;
  if (collapsed) {
    return (
      <div className="wasmoffice-pdf-sidebar-collapsed">
        <button
          type="button"
          className="wasmoffice-icon-command"
          aria-label={zh ? "展开页面栏" : "Expand pages sidebar"}
          title={zh ? "展开页面栏" : "Expand pages sidebar"}
          aria-expanded={false}
          onClick={() => toggleSidebar(editor)}
        >
          <Icon name="chevron-right" />
        </button>
      </div>
    );
  }
  return (
    <nav
      className="wasmoffice-sidebar wasmoffice-pdf-sidebar"
      aria-label={t.pages}
    >
      <div className="wasmoffice-pdf-sidebar-header">
        <span>{t.pages}</span>
        <button
          type="button"
          className="wasmoffice-icon-command"
          aria-label={zh ? "收起页面栏" : "Collapse pages sidebar"}
          title={zh ? "收起页面栏" : "Collapse pages sidebar"}
          aria-expanded={true}
          onClick={() => toggleSidebar(editor)}
        >
          <Icon name="chevron-left" />
        </button>
      </div>
      <SidebarDestinations
        store={navigation}
        controller={controller}
        state={state}
        file={file}
        disabled={disabled}
        kind="outlines"
      />
      {pages.map((page, index) => (
        <CatalogButton
          controller={controller}
          type="button"
          key={page.id}
          navigation
          disabled={disabled}
          aria-current={state.document?.page === index ? "page" : undefined}
          className="wasmoffice-page-thumb"
          onClick={() => controller.run(() => file.editor.goToPage(page.id))}
        >
          <CachedThumbnail
            cache={thumbnails}
            id={page.id}
            className="wasmoffice-page-thumb-image"
          />
          <span className="wasmoffice-page-thumb-label">
            {t.pages} {index + 1}
          </span>
        </CatalogButton>
      ))}
      <SidebarDestinations
        store={navigation}
        controller={controller}
        state={state}
        file={file}
        disabled={disabled}
        kind="links"
      />
    </nav>
  );
}

interface SidebarNavigation {
  outlines: PdfNavigation["outlines"];
  links: PdfNavigation["links"];
  error: string;
}

function useSidebarNavigation(
  controller: PanelProps["controller"],
  editor: PanelProps["file"]["editor"],
): EditorStore<SidebarNavigation> {
  const store = useMemo(
    () =>
      new EditorStore<SidebarNavigation>({
        outlines: [],
        links: [],
        error: "",
      }),
    [editor],
  );
  useLayoutEffect(() => {
    let request = 0;
    let wanted: { page: string; revision: number } | undefined;
    const refresh = () => {
      const { page, revision } = editor.snapshot;
      if (wanted?.page === page && wanted.revision === revision) return;
      wanted = { page, revision };
      const id = ++request;
      void editor.navigation(page).then(
        ({ outlines, links }) => {
          if (id !== request) return;
          const visible = links.filter((link) => link.page === page);
          store.publish({
            outlines: equalProjection(outlines, store.get("outlines"))
              ? store.get("outlines")
              : outlines,
            links: equalProjection(visible, store.get("links"))
              ? store.get("links")
              : visible,
            error: "",
          });
        },
        (error: unknown) => {
          if (id !== request) return;
          store.publish({
            outlines: [],
            links: [],
            error:
              error instanceof Error
                ? error.message
                : "PDF navigation is unavailable",
          });
        },
      );
    };
    // Subscribe first because navigation can publish a pending operation synchronously.
    const unsubscribe = controller.subscribe(refresh);
    refresh();
    return () => {
      request++;
      unsubscribe();
    };
  }, [controller, editor, store]);
  return store;
}

function SidebarDestinations({
  store,
  controller,
  file,
  state,
  disabled,
  kind,
}: PanelProps & {
  store: EditorStore<SidebarNavigation>;
  kind: "outlines" | "links";
}) {
  const entries = useEditorSlice(store, kind, identity);
  const error = useEditorSlice(store, "error", identity);
  const locked = useCatalogLocked(controller);
  const navigate = (page: string) =>
    controller.run(() => file.editor.goToPage(page));
  return (
    <>
      {kind === "outlines" && error && (
        <p role="status">{pdfReason(state.locale, error)}</p>
      )}
      {entries.map((entry) => {
        const outline = "level" in entry;
        const label = outline
          ? entry.title
          : entry.target.uri ||
            (state.locale === "zh-CN" ? "页面链接" : "Page link");
        return (
          <div
            key={entry.id}
            style={
              outline
                ? { marginInlineStart: `${entry.level * 12}px` }
                : undefined
            }
          >
            <Destination
              target={entry.target}
              label={label}
              disabled={disabled || locked}
              navigate={navigate}
            />
          </div>
        );
      })}
    </>
  );
}

function Destination({
  target,
  label,
  disabled,
  navigate,
}: {
  target: PdfDestination;
  label: string;
  disabled: boolean;
  navigate(page: string): unknown;
}) {
  if (target.kind === "uri" && !disabled)
    return (
      <a href={target.uri} target="_blank" rel="noopener noreferrer">
        {label}
      </a>
    );
  return (
    <button
      type="button"
      disabled={disabled || target.kind === "blocked"}
      title={target.reason}
      onClick={() => navigate(target.page)}
    >
      {label}
    </button>
  );
}
