import { useDeferredValue, useEffect, useState, type ReactNode } from "react";
import type { EditorController } from "./controller.js";
import { EditorSettings, LeaveConfirmation } from "./controls.js";
import { EditorRibbon, EditorSurface } from "./ribbon.js";
import { Details, Zoom } from "./panels.js";
import { Icon } from "./icons.js";
import { AccentIcon, type AccentIconName } from "./accent-icons.js";
import { messages } from "./messages.js";
import {
  editorFontProfile,
  type EditorHost,
  type EditorSlots,
  type PanelSlot,
} from "./types.js";
import {
  EditorCommandButton,
  EditorCommandProvider,
  useEditorCommand,
} from "./commands.js";
import {
  ExternalImportNoticeDialog,
  InfoCircleIcon,
  useExternalImportAction,
} from "./import-notice.js";
import type { ExternalImportNotice } from "./import-notice-model.js";
import { equalProjection, type InspectorTask } from "./editor-slices.js";
import { getPanel } from "./panel-state.js";
import { useHasMatchingPluginPanel, PluginTaskPanel } from "./plugin-host.js";
import { equalFields, identity, useEditorSlice } from "./use-editor-slice.js";

export interface ShellProps<E extends EditorHost> {
  controller: EditorController<E>;
  portal: HTMLElement;
}

const badges: Record<string, AccentIconName> = {
  docx: "file-text",
  xlsx: "file-spreadsheet",
  pptx: "presentation",
  pdf: "file",
};

export function ShellSlot<E extends EditorHost>({
  controller,
  portal,
  name,
  children,
}: ShellProps<E> & { name: keyof EditorSlots; children: ReactNode }) {
  const slot = useEditorSlice(
    controller.store,
    "shell",
    (shell) => shell.slots?.[name],
  );
  if (slot === undefined) return children;
  if (!slot) return null;
  return (
    <CustomSlot
      controller={controller}
      portal={portal}
      name={name}
      render={slot}
    />
  );
}

function CustomSlot<E extends EditorHost>({
  controller,
  portal,
  name,
  render,
}: ShellProps<E> & {
  name: keyof EditorSlots;
  render: NonNullable<EditorSlots[keyof EditorSlots]>;
}) {
  const {
    file,
    document: snapshot,
    mode,
    locale,
  } = useEditorSlice(controller.store, "document", identity);
  if (!file || !snapshot) return null;
  const content = render(
    controller.isReadOnlyLocked
      ? {
          available: true,
          ...(controller.viewerHandle
            ? { instance: controller.viewerHandle }
            : {}),
          commands: controller.viewerCommands,
          snapshot,
          mode,
          portal,
          showTask: (task) => controller.showTask(task),
          focus: () => file.editor.focus(),
        }
      : {
          available: true,
          ...(controller.mountedHandle
            ? { instance: controller.mountedHandle }
            : {}),
          editor: file.editor,
          commands: controller.commands,
          snapshot,
          mode,
          portal,
          showTask: (task) => controller.showTask(task),
          focus: () => file.editor.focus(),
        },
  );
  const body = controller.isReadOnlyLocked ? (
    <EditorCommandProvider commands={controller.viewerCommands}>
      {content}
    </EditorCommandProvider>
  ) : (
    content
  );
  return name === "toolbar" ? (
    <div
      className="wasmoffice-custom-toolbar"
      role="group"
      aria-label={messages(locale).edit}
    >
      {body}
    </div>
  ) : (
    body
  );
}

export function ProductRegion<E extends EditorHost>({
  controller,
  portal,
  slot,
  task,
}: ShellProps<E> & { slot: PanelSlot; task?: InspectorTask | undefined }) {
  const { store, product } = controller;
  useEditorSlice(
    store,
    "shell",
    (shell) => [
      shell.file,
      shell.mode,
      shell.locale,
      shell.loading,
      shell.saving,
      shell.commentAuthor,
    ],
    equalFields,
  );
  useEditorSlice(store, "interactionLock", identity);
  useEditorSlice(
    store,
    "document",
    (state) => {
      const editor = state.file?.editor;
      if (!editor) return [];
      return (
        product.observe?.(slot, editor, task?.id) ?? [
          state.document?.revision,
          state.document?.page,
          state.document?.selection,
          state.document?.draft,
          state.document?.data,
        ]
      );
    },
    equalProjection,
  );
  const panel = getPanel(
    controller,
    portal,
    task,
    slot === "properties"
      ? "properties"
      : slot === "before-surface" || slot === "below-surface"
        ? "edit"
        : "normal",
  );
  if (!panel) return null;
  return product.render(slot, panel);
}

export function InspectorRegion<E extends EditorHost>(props: ShellProps<E>) {
  const { controller } = props;
  const task = useEditorSlice(controller.store, "inspector", identity);
  const deferred = useDeferredValue(task);
  const visible =
    task && deferred?.documentId === task.documentId ? deferred : task;
  useEffect(() => {
    if (!visible?.findFocus || task !== visible) return;
    const frame = requestAnimationFrame(() => {
      const input = controller.host.shadowRoot?.querySelector<HTMLInputElement>(
        '.wasmoffice-task-panel input:not([type="checkbox"]):not([type="radio"]):not([type="hidden"])',
      );
      input?.focus();
      input?.select();
    });
    return () => cancelAnimationFrame(frame);
  }, [controller, task, visible]);
  const hasPluginPanel = useHasMatchingPluginPanel(
    controller,
    visible?.id ?? "",
  );
  return (
    visible &&
    (hasPluginPanel ? (
      <PluginTaskPanel
        controller={controller}
        portal={props.portal}
        task={visible}
      />
    ) : (
      <ProductRegion {...props} slot="properties" task={visible} />
    ))
  );
}

export function CatalogRegion<E extends EditorHost>({
  controller,
  portal,
  slot,
}: ShellProps<E> & { slot: "pages-list" | "after-surface" }) {
  useEditorSlice(controller.store, "catalog", identity);
  useEditorSlice(
    controller.store,
    "shell",
    (shell) => [shell.locale, shell.mode],
    equalFields,
  );
  // Thumbnail fetches and item URLs have separate subscriptions.
  useEditorSlice(
    controller.store,
    "interactionLock",
    ({ recoveryNeeded }) => recoveryNeeded,
  );
  const panel = getPanel(controller, portal);
  return (
    panel && controller.product.render(slot, { ...panel, disabled: false })
  );
}

export function SurfaceRegion<E extends EditorHost>(props: ShellProps<E>) {
  const { controller, portal } = props;
  useEditorSlice(
    controller.store,
    "shell",
    (shell) => [shell.locale, shell.file, shell.mode],
    equalFields,
  );
  return <EditorSurface {...props} panel={getPanel(controller, portal)} />;
}

export function RibbonRegion<E extends EditorHost>(props: ShellProps<E>) {
  const { controller } = props;
  useEditorSlice(controller.store, "shell", identity);
  useEditorSlice(controller.store, "interactionLock", identity);
  useEditorSlice(controller.store, "inspector", (task) => task?.id);
  useEditorSlice(controller.store, "selectionToolbar", identity);
  return (
    <EditorRibbon
      {...props}
      editDisabled={controller.store.get("interactionLock").editDisabled}
    />
  );
}

export function Caption<E extends EditorHost>(props: ShellProps<E>) {
  const { controller } = props;
  const state = useEditorSlice(controller.store, "shell", identity);
  const notice =
    state.showImportNotice !== false ? state.importNotice : undefined;
  if (notice) {
    return <CaptionWithImport {...props} notice={notice} />;
  }
  const t = messages(state.locale);
  const { format, tabs } = controller.product;
  return (
    <header className="wasmoffice-caption">
      <div className="wasmoffice-caption-main">
        <span
          className="wasmoffice-doc-badge"
          data-format={format}
          aria-hidden="true"
        >
          <AccentIcon name={badges[format] ?? "file"} />
        </span>
        <span className="wasmoffice-title" title={state.name}>
          {state.name}
        </span>
        <SaveState controller={controller} />
      </div>
      <div className="wasmoffice-caption-actions">
        {tabs &&
          state.mode === "edit" &&
          state.slots?.toolbar === undefined && (
            <div
              className="wasmoffice-quick-history"
              role="group"
              aria-label={t.history}
            >
              <EditorCommandButton id="undo">
                {state.hasFile ? undefined : t.undo}
              </EditorCommandButton>
              <EditorCommandButton id="redo">
                {state.hasFile ? undefined : t.redo}
              </EditorCommandButton>
            </div>
          )}
        <ShellSlot {...props} name="actions">
          <ProductRegion {...props} slot="actions" />
        </ShellSlot>
        <SaveButton controller={controller} />
        <EditorSettings {...props} state={controller.getUiSnapshot()} />
      </div>
    </header>
  );
}

function CaptionWithImport<E extends EditorHost>(
  props: ShellProps<E> & { readonly notice: ExternalImportNotice },
) {
  const { controller, portal, notice } = props;
  const state = useEditorSlice(controller.store, "shell", identity);
  const t = messages(state.locale);
  const { format, tabs } = controller.product;
  const action = useExternalImportAction({
    notice,
    locale: state.locale,
    onCreateEditableCopy: state.onCreateEditableCopy,
    portalContainer: portal,
  });
  const canCreateCopy = action.model.canCreateEditableCopy;
  const displayTitle =
    notice.previewOnly || Boolean(state.onCreateEditableCopy)
      ? notice.sourceName
      : state.name;
  return (
    <>
      <header className="wasmoffice-caption">
        <div className="wasmoffice-caption-main">
          <span
            className="wasmoffice-doc-badge"
            data-format={format}
            aria-hidden="true"
          >
            <AccentIcon name={badges[format] ?? "file"} />
          </span>
          <span className="wasmoffice-title" title={displayTitle}>
            {displayTitle}
          </span>
          <aside
            role="status"
            aria-live="polite"
            className="wasmoffice-import-notice wasmoffice-caption-import"
            data-wasmoffice-import-notice=""
            data-preview-only={String(notice.previewOnly)}
            data-source-format={notice.sourceFormat}
            data-target-format={notice.targetFormat}
          >
            <button
              type="button"
              className="wasmoffice-caption-import-trigger"
              data-wasmoffice-action="open-details"
              aria-haspopup="dialog"
              aria-expanded={action.detailsOpen}
              title={action.model.captionStatusLabel}
              onClick={() => action.setDetailsOpen(true)}
            >
              <span
                className="wasmoffice-caption-import-dot"
                aria-hidden="true"
              />
              <span className="wasmoffice-caption-import-label">
                {action.model.captionStatusLabel}
              </span>
              <InfoCircleIcon />
            </button>
          </aside>
        </div>
        <div className="wasmoffice-caption-actions">
          {!canCreateCopy &&
            tabs &&
            state.mode === "edit" &&
            state.slots?.toolbar === undefined && (
              <div
                className="wasmoffice-quick-history"
                role="group"
                aria-label={t.history}
              >
                <EditorCommandButton id="undo">
                  {state.hasFile ? undefined : t.undo}
                </EditorCommandButton>
                <EditorCommandButton id="redo">
                  {state.hasFile ? undefined : t.redo}
                </EditorCommandButton>
              </div>
            )}
          <ShellSlot {...props} name="actions">
            <ProductRegion {...props} slot="actions" />
          </ShellSlot>
          {canCreateCopy ? (
            <button
              type="button"
              className="wasmoffice-caption-command"
              data-emphasis="true"
              data-wasmoffice-action="create-editable-copy"
              aria-busy={action.pending}
              disabled={action.pending}
              onClick={action.handleCreateCopy}
            >
              {action.pending
                ? action.model.pendingLabel
                : action.model.actionLabel}
            </button>
          ) : notice.previewOnly ? null : (
            <SaveButton controller={controller} />
          )}
          <EditorSettings {...props} state={controller.getUiSnapshot()} />
        </div>
      </header>
      {action.error && !action.detailsOpen && (
        <div className="wasmoffice-message" data-error="true">
          <span role="alert">{action.error}</span>
        </div>
      )}
      <ExternalImportNoticeDialog
        notice={notice}
        open={action.detailsOpen}
        onOpenChange={action.setDetailsOpen}
        locale={state.locale}
        theme={state.theme}
        onCreateEditableCopy={
          state.onCreateEditableCopy ? action.handleCreateCopy : undefined
        }
        creatingCopy={action.pending}
        copyError={action.error}
        portalContainer={portal}
      />
    </>
  );
}

function SaveState<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  const { locale, loading, saving } = useEditorSlice(
    controller.store,
    "shell",
    identity,
  );
  const modified = useEditorSlice(
    controller.store,
    "status",
    (status) => status.modified,
  );
  const saveState =
    loading || saving ? "busy" : modified ? "modified" : "saved";
  const t = messages(locale);
  return (
    <span
      className="wasmoffice-save-state"
      data-state={saveState}
      role="status"
    >
      {loading
        ? t.loading
        : saving
          ? t.saving
          : modified
            ? t.modified
            : t.saved}
    </span>
  );
}

function SaveButton<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  const { locale, saving } = useEditorSlice(
    controller.store,
    "shell",
    identity,
  );
  const modified = useEditorSlice(
    controller.store,
    "status",
    (status) => status.modified,
  );
  const save = useEditorCommand("save", controller.commands);
  return (
    <button
      type="button"
      className="wasmoffice-caption-command"
      data-emphasis={(modified && save?.enabled) || undefined}
      disabled={!save?.enabled && !saving}
      aria-disabled={!save?.enabled}
      data-disabled={!save?.enabled || undefined}
      aria-description={save?.disabledReason}
      onClick={() => {
        if (save?.enabled)
          void controller.commands.execute("save").catch(() => {});
      }}
    >
      <Icon name="save" />
      {save?.label ?? messages(locale).save}
    </button>
  );
}

export function Notices<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  const [dismissed, setDismissed] = useState<string>();
  const { file, locale, loading, saving } = useEditorSlice(
    controller.store,
    "shell",
    identity,
  );
  const [
    recoveryNeeded,
    recoveryBlocked,
    unconfirmedEdit,
    viewDegraded,
    viewError,
    attempt,
    result,
    error,
    message,
  ] = useEditorSlice(
    controller.store,
    "status",
    (status) =>
      [
        status.recoveryNeeded,
        status.recoveryBlocked,
        status.unconfirmedEdit,
        status.viewDegraded,
        status.viewError,
        status.recoveryAttempt,
        status.recoveryResult,
        status.error,
        status.message,
      ] as const,
    equalFields,
  );
  const unrecoverable = useEditorSlice(
    controller.store,
    "document",
    ({ document }) =>
      !!document?.closed ||
      !!document?.paused ||
      document?.recoveryResult === "running",
  );
  const documentId = file?.editor.getSnapshot().documentId;
  const t = messages(locale);
  const damaged = recoveryNeeded || viewDegraded;
  const recoveryText =
    result === "running"
      ? t.recoveryRunning
      : result === "failed"
        ? t.recoveryFailed
        : result === "degraded"
          ? t.recoveryDegraded
          : result === "restored"
            ? t.recoveryRestored
            : undefined;
  const warning =
    documentId &&
    dismissed !== documentId &&
    Object.keys(editorFontProfile(controller)).some(
      (key) => key === "*" || key.startsWith("*|"),
    );
  return (
    <>
      {(damaged ||
        recoveryBlocked ||
        unconfirmedEdit ||
        message ||
        recoveryText) && (
        <div
          className="wasmoffice-message"
          data-error={!!(recoveryNeeded || recoveryBlocked)}
        >
          <span
            role={recoveryNeeded || recoveryBlocked ? "alert" : "status"}
            data-recovery-attempt={attempt}
          >
            {[
              recoveryText,
              unconfirmedEdit ? t.recoveryUnconfirmed : "",
              recoveryBlocked ? t.recoveryOriginal : "",
              recoveryNeeded
                ? (error && controller.errorMessage(error)) || t.stopped
                : viewDegraded
                  ? (viewError && controller.errorMessage(viewError)) ||
                    (recoveryText ? "" : t.recoveryDegraded)
                  : message,
            ]
              .filter(Boolean)
              .join(" ")}
          </span>
          {damaged && (
            <button
              type="button"
              disabled={loading || unrecoverable}
              onClick={controller.recover}
            >
              {t.recover}
            </button>
          )}
          {(recoveryNeeded || recoveryBlocked) &&
            controller.confirmed.available && (
              <button
                type="button"
                disabled={loading || saving}
                onClick={controller.saveConfirmed}
              >
                {t.saveConfirmed}
              </button>
            )}
        </div>
      )}
      {warning && (
        <div className="wasmoffice-notice">
          <AccentIcon name="triangle-alert" />
          <span role="status">{t.fontFallbackWarning}</span>
          <button
            type="button"
            className="wasmoffice-icon-command"
            aria-label={t.dismiss}
            title={t.dismiss}
            onClick={() => setDismissed(documentId)}
          >
            <Icon name="close" />
          </button>
        </div>
      )}
    </>
  );
}

export function Loading<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  const [loading, locale] = useEditorSlice(
    controller.store,
    "shell",
    (shell) => [shell.loading, shell.locale] as const,
    equalFields,
  );
  const t = messages(locale);
  return (
    loading && (
      <div className="wasmoffice-loading" role="status">
        <div>
          <p>{t.loading}</p>
          <button type="button" onClick={() => controller.cancelOpening()}>
            {t.cancel}
          </button>
        </div>
      </div>
    )
  );
}

export function StatusBar<E extends EditorHost>(props: ShellProps<E>) {
  const { controller } = props;
  const locale = useEditorSlice(
    controller.store,
    "shell",
    (shell) => shell.locale,
  );
  return (
    <footer className="wasmoffice-status" aria-label={messages(locale).ready}>
      <ShellSlot {...props} name="status">
        <ProductRegion {...props} slot="status" />
      </ShellSlot>
      <StatusText controller={controller} />
      <ViewportZoom {...props} />
      <Diagnostics controller={controller} />
    </footer>
  );
}

function ViewportZoom<E extends EditorHost>({
  controller,
  portal,
}: ShellProps<E>) {
  useEditorSlice(
    controller.store,
    "shell",
    (shell) => [shell.file, shell.locale],
    equalFields,
  );
  useEditorSlice(
    controller.store,
    "status",
    (status) => [status.zoom, status.autoZoom],
    equalFields,
  );
  useEditorSlice(
    controller.store,
    "interactionLock",
    ({ disabled }) => disabled,
  );
  const panel = getPanel(controller, portal);
  return panel && <Zoom {...panel} />;
}

function Diagnostics<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  useEditorSlice(controller.store, "shell", (shell) => shell.locale);
  useEditorSlice(
    controller.store,
    "status",
    (status) => [status.diagnostics, status.readOnlyReason],
    equalFields,
  );
  return (
    <Details
      state={controller.getUiSnapshot()}
      localize={(reason) => controller.errorMessage(reason)}
    />
  );
}

function StatusText<E extends EditorHost>({
  controller,
}: Pick<ShellProps<E>, "controller">) {
  const locale = useEditorSlice(
    controller.store,
    "shell",
    (shell) => shell.locale,
  );
  const [
    page,
    pageCount,
    selection,
    draft,
    recoveryNeeded,
    error,
    outputMessage,
  ] = useEditorSlice(
    controller.store,
    "status",
    ({
      page,
      pageCount,
      selection,
      draft,
      recoveryNeeded,
      error,
      outputMessage,
    }) =>
      [
        page,
        pageCount,
        selection,
        draft,
        recoveryNeeded,
        error,
        outputMessage,
      ] as const,
    equalFields,
  );
  const statusError =
    !recoveryNeeded && error && controller.errorMessage(error);
  const [openError, setOpenError] = useState<string>();
  const t = messages(locale);
  return (
    <>
      {draft && <span>{t.draftTitle}</span>}
      <span>
        {controller.product.addressStatus
          ? `${t.address} ${selection ?? ""}`
          : `${(page ?? 0) + 1} / ${pageCount ?? 0}`}
      </span>
      <div className="wasmoffice-status-spacer">
        <span role="status" title={outputMessage}>
          {outputMessage}
        </span>
        {statusError && (
          <details
            className="wasmoffice-status-error"
            key={statusError}
            onToggle={(event) =>
              setOpenError(event.currentTarget.open ? statusError : undefined)
            }
          >
            <summary title={statusError}>
              <span role="alert">{statusError}</span>
            </summary>
            {openError === statusError && <p>{statusError}</p>}
          </details>
        )}
      </div>
    </>
  );
}

export function LeaveRegion<E extends EditorHost>(props: ShellProps<E>) {
  const { controller } = props;
  useEditorSlice(
    controller.store,
    "shell",
    (shell) => [shell.locale, shell.dialog, shell.onSave],
    equalFields,
  );
  return <LeaveConfirmation {...props} state={controller.getUiSnapshot()} />;
}
