import { useEffect, useState, useSyncExternalStore } from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import { Icon } from "@wasmoffice/ui/icons";
import { messages } from "@wasmoffice/ui/messages";
import type { PdfEditor } from "@wasmoffice/pdf/web";
import type { PanelProps } from "./context.js";

interface SidebarStore {
  collapsed: boolean;
  listeners: Set<() => void>;
}

const sidebarStores = new WeakMap<PdfEditor, SidebarStore>();

function getSidebarStore(editor: PdfEditor): SidebarStore {
  let store = sidebarStores.get(editor);
  if (!store) {
    store = { collapsed: false, listeners: new Set() };
    sidebarStores.set(editor, store);
  }
  return store;
}

export function useSidebarCollapsed(editor: PdfEditor): boolean {
  const store = getSidebarStore(editor);
  return useSyncExternalStore(
    (listener) => {
      store.listeners.add(listener);
      return () => {
        store.listeners.delete(listener);
      };
    },
    () => store.collapsed,
    () => store.collapsed,
  );
}

export function toggleSidebar(editor: PdfEditor): void {
  const store = getSidebarStore(editor);
  store.collapsed = !store.collapsed;
  for (const listener of store.listeners) listener();
}

export function PdfNavigationBar({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const t = messages(state.locale);
  const zh = state.locale === "zh-CN";
  const snapshot = file.editor.getSnapshot();
  const page = snapshot.page;
  const count = snapshot.pageCount;
  const [draftPage, setDraftPage] = useState(String(page + 1));

  useEffect(() => {
    setDraftPage(String(page + 1));
  }, [page]);

  const navigate = (index: number) =>
    controller.run(() => file.navigate(index));

  const commitJump = (raw: string) => {
    const parsed = Number.parseInt(raw.trim(), 10);
    if (!Number.isFinite(parsed) || count <= 0) {
      setDraftPage(String(page + 1));
      return;
    }
    const target = Math.max(1, Math.min(count, parsed));
    setDraftPage(String(target));
    if (target - 1 !== page) navigate(target - 1);
  };

  return (
    <Group label={t.navigation}>
      <Command
        label={t.previous}
        icon="chevron-left"
        disabled={disabled || page <= 0}
        action={() => navigate(page - 1)}
      />
      <label className="wasmoffice-pdf-page-jump">
        <span className="wasmoffice-sr-only">
          {zh ? "跳转到页码" : "Jump to page"}
        </span>
        <input
          type="number"
          min={1}
          max={Math.max(1, count)}
          step={1}
          value={draftPage}
          disabled={disabled || count <= 1}
          aria-label={zh ? "跳转到页码" : "Jump to page"}
          onChange={(event) => setDraftPage(event.currentTarget.value)}
          onBlur={(event) => commitJump(event.currentTarget.value)}
          onKeyDown={(event) => {
            if (event.nativeEvent.isComposing) return;
            if (event.key === "Enter") {
              event.preventDefault();
              commitJump(event.currentTarget.value);
            } else if (event.key === "Escape") {
              event.preventDefault();
              setDraftPage(String(page + 1));
              event.currentTarget.blur();
            }
          }}
        />
        <span className="wasmoffice-page-count">/ {count}</span>
      </label>
      <Command
        label={t.next}
        icon="chevron-right"
        disabled={disabled || page + 1 >= count}
        action={() => navigate(page + 1)}
      />
    </Group>
  );
}

export function PdfViewCommands({
  controller,
  state,
  file,
  disabled,
}: PanelProps) {
  const zh = state.locale === "zh-CN";
  const editor = file.editor;
  const data = editor.getSnapshot().data;
  const collapsed = useSidebarCollapsed(editor);
  const blocked = disabled || !!state.document?.draft;
  const rotateBlocked =
    blocked ||
    state.mode === "view" ||
    !data.query.canRotatePages ||
    !!state.document?.recoveryNeeded;

  return (
    <>
      <Group label={zh ? "阅读模式" : "Reading mode"}>
        {(
          [
            ["single", zh ? "单页" : "Single page", "file-preview"],
            ["continuous", zh ? "连续" : "Continuous", "file-stack"],
            ["double", zh ? "双页" : "Two pages", "columns-2"],
          ] as const
        ).map(([mode, label, icon]) => (
          <Command
            key={mode}
            label={label}
            icon={icon}
            disabled={blocked}
            pressed={data.readingMode === mode}
            action={() => controller.run(() => editor.setReadingMode(mode))}
          />
        ))}
      </Group>
      <Group label={zh ? "页面旋转" : "Page rotation"}>
        <Command
          label={zh ? "逆时针旋转" : "Rotate counter-clockwise"}
          icon="undo"
          disabled={rotateBlocked}
          action={() => controller.run(() => editor.operations.rotate(-90))}
        />
        <Command
          label={zh ? "顺时针旋转" : "Rotate clockwise"}
          icon="redo"
          disabled={rotateBlocked}
          action={() => controller.run(() => editor.operations.rotate(90))}
        />
      </Group>
      <Group label={zh ? "侧边栏" : "Sidebar"}>
        <Command
          label={zh ? "页面栏" : "Pages sidebar"}
          icon="layers"
          disabled={disabled}
          pressed={!collapsed}
          action={() => toggleSidebar(editor)}
        />
      </Group>
    </>
  );
}

export function PdfMarqueeBanner({ state, file }: PanelProps) {
  const zh = state.locale === "zh-CN";
  const mode = file.editor.getSnapshot().data.marqueeMode;
  if (!mode) return null;
  const hint =
    mode === "redaction"
      ? zh
        ? "框选脱敏模式：在页面上拖拽框选要脱敏的区域，按 Esc 取消。"
        : "Marquee redaction: drag on a page to mark a redaction region, or press Escape to cancel."
      : mode === "note"
        ? zh
          ? "框选便笺模式：在页面上点击或拖拽定位便笺，按 Esc 取消。"
          : "Marquee note: click or drag on a page to place a note, or press Escape to cancel."
        : zh
          ? "框选矩形批注模式：在页面上拖拽绘制批注区域，按 Esc 取消。"
          : "Region box: drag on a page to draw an annotation box, or press Escape to cancel.";
  return (
    <div className="wasmoffice-pdf-marquee-banner" role="status">
      <span>{hint}</span>
      <button
        type="button"
        className="wasmoffice-command"
        onClick={() => file.editor.cancelMarquee()}
      >
        <Icon name="close" />
        {zh ? "取消框选" : "Cancel marquee"}
      </button>
    </div>
  );
}
