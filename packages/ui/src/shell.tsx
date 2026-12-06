import {
  useEffect,
  useRef,
  useState,
  useSyncExternalStore,
  type ReactNode,
} from "react";
import { CSPProvider } from "@base-ui/react/csp-provider";
import type { EditorController } from "./controller.js";
import { EditorSettings, LeaveConfirmation } from "./controls.js";
import { EditorRibbon, EditorSurface } from "./ribbon.js";
import { Details, Zoom } from "./panels.js";
import { Icon } from "./icons.js";
import { AccentIcon, type AccentIconName } from "./accent-icons.js";
import { messages } from "./messages.js";
import type { EditorHost, EditorSlots, EditorSlotContext } from "./types.js";
import {
  EditorCommandButton,
  EditorCommandProvider,
  useEditorCommand,
} from "./commands.js";

const badges: Record<string, AccentIconName> = {
  docx: "file-text",
  xlsx: "file-spreadsheet",
  pptx: "presentation",
  pdf: "file",
};

export function EditorShell<E extends EditorHost>({
  controller,
  portal,
}: {
  controller: EditorController<E>;
  portal: HTMLElement;
}) {
  const state = useSyncExternalStore(
    controller.subscribe,
    controller.getUiSnapshot,
    controller.getUiSnapshot,
  );
  const [notice, setNotice] = useState<string>();
  const [statusErrorOpen, setStatusErrorOpen] = useState(false);
  const [findFocusToken, setFindFocusToken] = useState(0);
  const composingField = useRef<HTMLInputElement | HTMLTextAreaElement | null>(
    null,
  );
  const [task, setTask] = useState<{
    documentId: string | undefined;
    id: string;
    selection: Promise<unknown> | undefined;
  }>();
  const t = messages(state.locale),
    file = state.file,
    snapshot = state.document;
  const currentTask =
    task?.documentId === snapshot?.documentId ? task : undefined;
  const outputMessage =
    state.feedback?.kind === "output" ? state.message : undefined;
  const error = state.error || snapshot?.error || "";
  const translatedError = error && controller.errorMessage(error);
  const statusError = snapshot?.stopped ? "" : translatedError;
  const findTaskId = controller.product.format === "pdf" ? "search" : "find";
  useEffect(() => {
    setStatusErrorOpen(false);
  }, [statusError]);
  useEffect(() => {
    if (!findFocusToken || currentTask?.id !== findTaskId) return;
    const frame = requestAnimationFrame(() => {
      const input = controller.host.shadowRoot?.querySelector<HTMLInputElement>(
        '.od-task-panel input:not([type="checkbox"]):not([type="radio"]):not([type="hidden"])',
      );
      if (!input) return;
      input.focus();
      input.select();
    });
    return () => cancelAnimationFrame(frame);
  }, [controller, currentTask?.id, findFocusToken, findTaskId]);
  const save = useEditorCommand("save", controller.commands);
  const disabled =
    state.loading ||
    !!snapshot?.paused ||
    !!snapshot?.composition ||
    !!snapshot?.dragging ||
    !!snapshot?.closed ||
    !!snapshot?.blocking;
  const editDisabled =
    disabled ||
    state.mode === "view" ||
    !!snapshot?.stopped ||
    !!snapshot?.readOnlyReason;
  const panel = file
    ? {
        controller,
        state,
        file,
        disabled,
        workspace: {
          task: currentTask?.id,
          taskSelection: currentTask?.selection,
          portal,
          showTask: (id?: string, selection?: Promise<unknown>) =>
            setTask(
              id
                ? { id, selection, documentId: snapshot?.documentId }
                : undefined,
            ),
        },
      }
    : undefined;
  const context: EditorSlotContext | undefined = file &&
    snapshot && {
      commands: controller.commands,
      snapshot,
      mode: state.mode,
      portal,
      focus: () => file.editor.focus(),
    };
  const slot = (name: keyof EditorSlots, fallback: ReactNode) => {
    const custom = controller.options.slots?.[name];
    if (custom === undefined) return fallback;
    if (!context || !custom) return null;
    const content = custom(context);
    return name === "toolbar" ? (
      <div className="od-custom-toolbar" role="group" aria-label={t.edit}>
        {content}
      </div>
    ) : (
      content
    );
  };
  const saveState =
    state.loading || state.saving
      ? "busy"
      : snapshot?.modified
        ? "modified"
        : "saved";
  const recover = () => controller.run(() => file?.recover());
  return (
    <EditorCommandProvider commands={controller.commands}>
      <CSPProvider nonce={controller.options.styleNonce}>
        <section
          className="od-root"
          lang={state.locale}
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
          aria-label={t.editorRegion.replace(
            "{format}",
            controller.product.format.toUpperCase(),
          )}
          onKeyDown={(event) => {
            if (
              event.defaultPrevented ||
              event.nativeEvent.isComposing ||
              snapshot?.composition
            )
              return;
            if (!(event.ctrlKey || event.metaKey) || event.altKey) return;
            const target = event.nativeEvent.composedPath()[0];
            if (!(target instanceof HTMLElement)) return;
            const root = target.getRootNode();
            if (
              !(root instanceof ShadowRoot) ||
              root !== controller.host.shadowRoot ||
              root.activeElement !== target
            )
              return;
            const key = event.key.toLowerCase();
            if (key === "s") {
              event.preventDefault();
              if (!target.closest('[role="dialog"]'))
                void controller.commands.execute("save").catch(() => {});
              return;
            }
            if (
              key === "f" &&
              !event.shiftKey &&
              file &&
              !state.loading &&
              !snapshot?.closed &&
              !snapshot?.stopped &&
              !target.closest('[role="dialog"]')
            ) {
              event.preventDefault();
              setTask({
                id: findTaskId,
                selection: undefined,
                documentId: snapshot?.documentId,
              });
              setFindFocusToken((token) => token + 1);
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
              (!target.matches("textarea") || !!target.closest(".od-surface"))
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
          <header className="od-caption">
            <div className="od-caption-main">
              <span
                className="od-doc-badge"
                data-format={controller.product.format}
                aria-hidden="true"
              >
                <AccentIcon
                  name={badges[controller.product.format] ?? "file"}
                />
              </span>
              <span className="od-title" title={state.name}>
                {state.name}
              </span>
              <span
                className="od-save-state"
                data-state={saveState}
                role="status"
              >
                {state.loading
                  ? t.loading
                  : state.saving
                    ? t.saving
                    : snapshot?.modified
                      ? t.modified
                      : t.saved}
              </span>
            </div>
            <div className="od-caption-actions">
              {controller.product.tabs &&
                state.mode === "edit" &&
                controller.options.slots?.toolbar === undefined && (
                  <div
                    className="od-quick-history"
                    role="group"
                    aria-label={t.history}
                  >
                    <EditorCommandButton id="undo">
                      {snapshot && !snapshot.closed ? undefined : t.undo}
                    </EditorCommandButton>
                    <EditorCommandButton id="redo">
                      {snapshot && !snapshot.closed ? undefined : t.redo}
                    </EditorCommandButton>
                  </div>
                )}
              {slot(
                "actions",
                panel && controller.product.render("actions", panel),
              )}
              <button
                type="button"
                className="od-caption-command"
                data-emphasis={
                  (snapshot?.modified && save?.enabled) || undefined
                }
                disabled={!save?.enabled && !state.saving}
                aria-disabled={!save?.enabled}
                data-disabled={!save?.enabled || undefined}
                aria-description={save?.disabledReason}
                onClick={() => {
                  if (save?.enabled)
                    void controller.commands.execute("save").catch(() => {});
                }}
              >
                <Icon name="save" />
                {save?.label ?? t.save}
              </button>
              <EditorSettings
                controller={controller}
                state={state}
                portal={portal}
              />
            </div>
          </header>
          {slot(
            "toolbar",
            <EditorRibbon
              controller={controller}
              state={state}
              panel={panel}
              portal={portal}
              editDisabled={editDisabled}
            />,
          )}
          {(snapshot?.stopped || (state.message && !outputMessage)) && (
            <div className="od-message" data-error={!!snapshot?.stopped}>
              <span role={snapshot?.stopped ? "alert" : "status"}>
                {snapshot?.stopped
                  ? translatedError || t.stopped
                  : state.message}
              </span>
              {snapshot?.stopped && (
                <button
                  type="button"
                  disabled={
                    state.loading || !!snapshot?.closed || !!snapshot?.blocking
                  }
                  onClick={recover}
                >
                  {t.recover}
                </button>
              )}
            </div>
          )}
          {file &&
            Object.keys(controller.options.resources.profile).some(
              (key) => key === "*" || key.startsWith("*|"),
            ) &&
            notice !== snapshot?.documentId && (
              <div className="od-notice">
                <AccentIcon name="triangle-alert" />
                <span role="status">{t.fontFallbackWarning}</span>
                <button
                  type="button"
                  className="od-icon-command"
                  aria-label={t.dismiss}
                  title={t.dismiss}
                  onClick={() => setNotice(snapshot?.documentId)}
                >
                  <Icon name="close" />
                </button>
              </div>
            )}
          <div className="od-workbench" data-format={controller.product.format}>
            {slot(
              "navigation",
              panel && controller.product.render("pages-list", panel),
            )}
            <div className="od-workspace">
              {panel &&
                controller.product.render("before-surface", {
                  ...panel,
                  disabled: editDisabled,
                })}
              <EditorSurface
                controller={controller}
                panel={panel}
                portal={portal}
              />
              {panel &&
                controller.product.render("below-surface", {
                  ...panel,
                  disabled: editDisabled,
                })}
              {state.loading && (
                <div className="od-loading" role="status">
                  <div>
                    <p>{t.loading}</p>
                    <button
                      type="button"
                      onClick={() => controller.cancelOpening()}
                    >
                      {t.cancel}
                    </button>
                  </div>
                </div>
              )}
            </div>
            {slot(
              "properties",
              panel &&
                controller.product.render("properties", {
                  ...panel,
                  disabled: disabled || state.mode === "view",
                }),
            )}
          </div>
          {panel && controller.product.render("after-surface", panel)}
          <footer className="od-status" aria-label={t.ready}>
            {slot(
              "status",
              panel && controller.product.render("status", panel),
            )}
            {snapshot?.draft && <span>{t.draftTitle}</span>}
            <span>
              {controller.product.addressStatus
                ? `${t.address} ${snapshot?.selection ?? ""}`
                : `${(snapshot?.page ?? 0) + 1} / ${snapshot?.pageCount ?? 0}`}
            </span>
            <div className="od-status-spacer">
              <span role="status" title={outputMessage}>
                {outputMessage}
              </span>
              {statusError && (
                <details
                  className="od-status-error"
                  key={statusError}
                  onToggle={(event) =>
                    setStatusErrorOpen(event.currentTarget.open)
                  }
                >
                  <summary title={statusError}>
                    <span role="alert">{statusError}</span>
                  </summary>
                  {statusErrorOpen && <p>{statusError}</p>}
                </details>
              )}
            </div>
            {panel && <Zoom {...panel} />}
            <Details
              state={state}
              localize={(reason) => controller.errorMessage(reason)}
            />
          </footer>
          <LeaveConfirmation
            controller={controller}
            state={state}
            portal={portal}
          />
        </section>
      </CSPProvider>
    </EditorCommandProvider>
  );
}
