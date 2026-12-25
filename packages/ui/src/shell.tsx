import { memo, useRef } from "react";
import { CSPProvider } from "@base-ui/react/csp-provider";
import { EditorCommandProvider } from "./commands.js";
import { messages } from "./messages.js";
import {
  dispatchPluginShortcut,
  PluginCanvasOverlay,
  PluginLifecycleBridge,
} from "./plugin-host.js";
import type { EditorHost } from "./types.js";
import { useEditorSlice } from "./use-editor-slice.js";
import {
  Caption,
  CatalogRegion,
  InspectorRegion,
  LeaveRegion,
  Loading,
  Notices,
  ProductRegion,
  RibbonRegion,
  ShellSlot,
  StatusBar,
  SurfaceRegion,
  type ShellProps,
} from "./shell-regions.js";

function hasDroppedFiles(dataTransfer: DataTransfer | null): boolean {
  return (
    !!dataTransfer &&
    (dataTransfer.files.length > 0 ||
      Array.from(dataTransfer.types).includes("Files"))
  );
}

export const EditorShell = memo(function EditorShell<E extends EditorHost>(
  props: ShellProps<E>,
) {
  const { controller } = props;
  const locale = useEditorSlice(
    controller.store,
    "shell",
    (shell) => shell.locale,
  );
  const composingField = useRef<HTMLInputElement | HTMLTextAreaElement | null>(
    null,
  );
  const t = messages(locale);
  const { format } = controller.product;
  const findTaskId = format === "pdf" ? "search" : "find";
  return (
    <EditorCommandProvider commands={controller.commands}>
      <CSPProvider nonce={controller.options.styleNonce}>
        <section
          className="wasmoffice-root"
          lang={locale}
          onCompositionStartCapture={(event) => {
            const field = event.target;
            if (
              field instanceof HTMLInputElement ||
              field instanceof HTMLTextAreaElement
            )
              composingField.current = field;
          }}
          onCompositionEndCapture={() => {
            composingField.current = null;
          }}
          onSubmitCapture={(event) => {
            // An IME Enter can implicitly submit a form before compositionend.
            if (composingField.current?.form === event.target) {
              event.preventDefault();
              event.stopPropagation();
            }
          }}
          onDragOver={(event) => {
            if (
              event.defaultPrevented ||
              (event.target instanceof HTMLInputElement &&
                event.target.type === "file") ||
              !hasDroppedFiles(event.dataTransfer)
            )
              return;
            event.preventDefault();
            const state = controller.getUiSnapshot();
            const snapshot = state.document;
            const canDrop =
              state.mode !== "view" &&
              controller.options.allowDropOpen !== false &&
              !!state.file &&
              !state.loading &&
              !state.saving &&
              !snapshot?.closed &&
              !snapshot?.composition &&
              !snapshot?.dragging;
            if (event.dataTransfer)
              event.dataTransfer.dropEffect = canDrop ? "copy" : "none";
          }}
          onDrop={(event) => {
            if (
              event.defaultPrevented ||
              (event.target instanceof HTMLInputElement &&
                event.target.type === "file") ||
              !hasDroppedFiles(event.dataTransfer)
            )
              return;
            event.preventDefault();
            const state = controller.getUiSnapshot();
            const snapshot = state.document;
            if (
              state.mode === "view" ||
              controller.options.allowDropOpen === false ||
              !state.file ||
              state.loading ||
              state.saving ||
              snapshot?.closed ||
              snapshot?.composition ||
              snapshot?.dragging
            )
              return;
            const dropped = event.dataTransfer?.files?.[0];
            if (dropped)
              void controller.run(() => controller.openFile(dropped));
          }}
          aria-label={t.editorRegion.replace("{format}", format.toUpperCase())}
          onKeyDown={(event) => {
            const state = controller.getUiSnapshot();
            const { file, document: snapshot } = state;
            const { disabled } = controller.store.get("interactionLock");
            if (
              event.defaultPrevented ||
              event.nativeEvent.isComposing ||
              snapshot?.composition
            )
              return;
            const target = event.nativeEvent.composedPath()[0];
            if (!(target instanceof HTMLElement)) return;
            const root = target.getRootNode();
            if (
              !(root instanceof ShadowRoot) ||
              root !== controller.host.shadowRoot ||
              root.activeElement !== target
            )
              return;
            if (dispatchPluginShortcut(controller, event.nativeEvent)) return;
            if (!(event.ctrlKey || event.metaKey) || event.altKey) return;
            const key = event.key.toLowerCase();
            if (key === "s") {
              event.preventDefault();
              if (
                state.mode !== "view" &&
                !target.closest('[role="dialog"]') &&
                controller.commands.getSnapshot("save")?.enabled
              )
                void controller.commands.execute("save").catch(() => {});
              return;
            }
            if (
              key === "f" &&
              !event.shiftKey &&
              file &&
              !state.loading &&
              !snapshot?.closed &&
              !snapshot?.recoveryNeeded &&
              !target.closest('[role="dialog"]')
            ) {
              event.preventDefault();
              controller.showTask(findTaskId, undefined, true);
              return;
            }
            const formatCommand =
              key === "b"
                ? "bold"
                : key === "i"
                  ? "italic"
                  : key === "u"
                    ? "underline"
                    : undefined;
            if (
              formatCommand &&
              controller.commands.getSnapshot(formatCommand) &&
              !target.closest('[role="dialog"]') &&
              !target.matches("input,select,[contenteditable=true]") &&
              (!target.matches("textarea") ||
                !!target.closest(".wasmoffice-surface"))
            ) {
              event.preventDefault();
              if (controller.commands.getSnapshot(formatCommand)?.enabled)
                void controller.commands.execute(formatCommand).catch(() => {});
              return;
            }
            if (
              !file ||
              disabled ||
              target.closest('[role="dialog"]') ||
              target.matches("input,textarea,select,[contenteditable=true]") ||
              (key !== "z" && key !== "y")
            )
              return;
            event.preventDefault();
            const id = key === "y" || event.shiftKey ? "redo" : "undo";
            if (controller.commands.getSnapshot(id)?.enabled)
              void controller.commands
                .execute(id)
                .then(() => {
                  if (
                    controller.getUiSnapshot().file === file &&
                    !file.editor.getSnapshot().closed
                  )
                    file.editor.focus();
                })
                .catch(() => {});
          }}
        >
          <Caption {...props} />
          <ShellSlot {...props} name="toolbar">
            <RibbonRegion {...props} />
          </ShellSlot>
          <Notices controller={controller} />
          <div className="wasmoffice-workbench" data-format={format}>
            <ShellSlot {...props} name="navigation">
              <CatalogRegion {...props} slot="pages-list" />
            </ShellSlot>
            <div className="wasmoffice-workspace">
              <ProductRegion {...props} slot="before-surface" />
              <SurfaceRegion {...props} />
              <ProductRegion {...props} slot="below-surface" />
              <PluginCanvasOverlay
                controller={controller}
                portal={props.portal}
              />
              <PluginLifecycleBridge controller={controller} />
              <Loading controller={controller} />
            </div>
            <ShellSlot {...props} name="properties">
              <InspectorRegion {...props} />
            </ShellSlot>
          </div>
          <CatalogRegion {...props} slot="after-surface" />
          <StatusBar {...props} />
          <LeaveRegion {...props} />
        </section>
      </CSPProvider>
    </EditorCommandProvider>
  );
});
