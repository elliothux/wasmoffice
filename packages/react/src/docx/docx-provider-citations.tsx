import {
  useState,
  useSyncExternalStore,
  type FormEvent,
  type KeyboardEvent,
} from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";

/** Restricted bibliographic search and preview panel for P40.4 citation providers. */
export function DocxProviderCitationsPanel({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
}) {
  const zh = state.locale === "zh-CN";
  const [query, setQuery] = useState("");
  const citations = useSyncExternalStore(
    (listener) => editor.citations.subscribe(listener),
    () => editor.citations.getState(),
  );
  const hasProvider = editor.citations.hasProvider();
  const activeIndex = Math.max(
    0,
    citations.results.findIndex(
      (entry) => entry.sourceId === citations.selectedSourceId,
    ),
  );
  const selected = citations.results[activeIndex];

  const onSearch = (event: FormEvent<HTMLFormElement>): void => {
    event.preventDefault();
    const trimmed = query.trim();
    if (!trimmed) return;
    controller.run(() => editor.citations.search(trimmed));
  };

  const onKeyDown = (event: KeyboardEvent<HTMLDivElement>): void => {
    if (citations.results.length === 0) return;
    if (event.key === "ArrowDown") {
      event.preventDefault();
      const next =
        citations.results[(activeIndex + 1) % citations.results.length]!;
      editor.citations.select(next.sourceId);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      const next =
        citations.results[
          (activeIndex - 1 + citations.results.length) %
            citations.results.length
        ]!;
      editor.citations.select(next.sourceId);
    } else if (event.key === "Home") {
      event.preventDefault();
      editor.citations.select(citations.results[0]!.sourceId);
    } else if (event.key === "End") {
      event.preventDefault();
      editor.citations.select(
        citations.results[citations.results.length - 1]!.sourceId,
      );
    } else if (event.key === "Enter" && selected && !disabled) {
      event.preventDefault();
      controller.run(() => editor.citations.insert(selected));
    }
  };

  const fields: readonly [string, string][] = selected
    ? [
        [zh ? "来源 ID" : "Source ID", selected.sourceId],
        [zh ? "标签" : "Tag", selected.tag || "—"],
        [zh ? "作者" : "Author", selected.author || "—"],
        [zh ? "标题" : "Title", selected.title || "—"],
        [zh ? "年份" : "Year", selected.year || "—"],
        [zh ? "出版方" : "Publisher", selected.publisher || "—"],
        [zh ? "链接" : "URL", selected.url || "—"],
        [zh ? "显示文本" : "Display text", selected.displayText],
      ]
    : [];

  return (
    <Group label={zh ? "外部引文" : "Provider citations"}>
      {!hasProvider && (
        <p role="note">
          {zh
            ? "未配置引文服务（CitationProvider）。宿主注入后可检索并插入引文。"
            : "No CitationProvider is configured. Inject one from the host to search and insert citations."}
        </p>
      )}
      <form onSubmit={onSearch}>
        <label>
          {zh ? "检索引文" : "Search citations"}
          <input
            type="search"
            value={query}
            disabled={
              disabled || !hasProvider || citations.status === "loading"
            }
            onChange={(event) => setQuery(event.currentTarget.value)}
          />
        </label>
        <div className="flex flex-wrap gap-1">
          <button
            type="submit"
            disabled={
              disabled ||
              !hasProvider ||
              !query.trim() ||
              citations.status === "loading"
            }
          >
            {zh ? "检索" : "Search"}
          </button>
          {citations.status === "loading" && (
            <Command
              label={zh ? "取消" : "Cancel"}
              icon="close"
              action={() => editor.citations.cancel()}
            />
          )}
        </div>
      </form>
      {citations.error && <p role="alert">{citations.error}</p>}
      {citations.results.length > 0 && (
        <div
          role="listbox"
          tabIndex={0}
          aria-label={zh ? "引文候选列表" : "Citation results"}
          aria-activedescendant={
            selected ? `citation-item-${selected.sourceId}` : undefined
          }
          onKeyDown={onKeyDown}
        >
          {citations.results.map((entry) => (
            <div
              key={entry.sourceId}
              id={`citation-item-${entry.sourceId}`}
              role="option"
              aria-selected={entry.sourceId === selected?.sourceId}
              onClick={() => editor.citations.select(entry.sourceId)}
            >
              <strong>{entry.displayText}</strong>
              {entry.year ? ` (${entry.year})` : ""}
            </div>
          ))}
        </div>
      )}
      {selected && (
        <>
          <dl>
            {fields.map(([label, value]) => (
              <div key={label}>
                <dt>{label}</dt>
                <dd>{value}</dd>
              </div>
            ))}
          </dl>
          <Command
            label={zh ? "插入引文" : "Insert citation"}
            icon="link-plus"
            disabled={disabled}
            action={() =>
              controller.run(() => editor.citations.insert(selected))
            }
          />
        </>
      )}
      {citations.pendingStaticFallback && (
        <div role="alert">
          <p>{citations.pendingStaticFallback.warning}</p>
          <div className="flex flex-wrap gap-1">
            <button
              type="button"
              disabled={disabled}
              onClick={() =>
                controller.run(() =>
                  editor.citations.insert(
                    citations.pendingStaticFallback!.entry,
                    {
                      allowStaticFallback: true,
                      kind: citations.pendingStaticFallback!.kind,
                    },
                  ),
                )
              }
            >
              {zh ? "确认插入静态文本" : "Insert as static text"}
            </button>
            <button
              type="button"
              onClick={() => editor.citations.dismissStaticFallback()}
            >
              {zh ? "取消" : "Cancel"}
            </button>
          </div>
        </div>
      )}
      {citations.lastResult && citations.lastResult.inserted && (
        <p role="status">
          {zh
            ? `已插入 ${citations.lastResult.sourceId}（标签：${citations.lastResult.tag}，${citations.lastResult.updatable ? "可更新域" : "静态文本"}${citations.lastResult.deduplicated ? "，已复用现有书目源" : ""}）。`
            : `Inserted ${citations.lastResult.sourceId} (tag: ${citations.lastResult.tag}, ${citations.lastResult.updatable ? "updatable field" : "static text"}${citations.lastResult.deduplicated ? ", reused existing source" : ""}).`}
        </p>
      )}
    </Group>
  );
}
