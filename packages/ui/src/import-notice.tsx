import { Dialog } from "@base-ui/react/dialog";
import { useEffect, useRef, useState } from "react";
import {
  deriveExternalImportNoticeModel,
  type DerivedExternalImportNotice,
  type ExternalImportNotice,
} from "./import-notice-model.js";
import {
  createImportNoticeStyles,
  getImportNoticeTokens,
  type NoticeControlId,
} from "./import-notice-styles.js";
import type { Locale, Theme } from "./types.js";

export type CreateEditableCopyHandler = (
  notice: ExternalImportNotice,
) => void | Promise<void>;

export interface ExternalImportNoticeDialogProps {
  readonly notice: ExternalImportNotice;
  readonly open: boolean;
  readonly onOpenChange: (open: boolean) => void;
  readonly locale?: Locale | undefined;
  readonly theme?: Theme | undefined;
  readonly onCreateEditableCopy?: CreateEditableCopyHandler | undefined;
  readonly creatingCopy?: boolean | undefined;
  readonly actionLabel?: string | undefined;
  readonly pendingLabel?: string | undefined;
  readonly copyError?: string | undefined;
  readonly onCreateEditableCopyError?: ((error: unknown) => void) | undefined;
  readonly portalContainer?: HTMLElement | ShadowRoot | null | undefined;
}

export interface UseExternalImportActionOptions {
  readonly notice: ExternalImportNotice;
  readonly locale?: Locale | undefined;
  readonly onCreateEditableCopy?: CreateEditableCopyHandler | undefined;
  readonly creatingCopy?: boolean | undefined;
  readonly actionLabel?: string | undefined;
  readonly pendingLabel?: string | undefined;
  readonly copyError?: string | undefined;
  readonly onCreateEditableCopyError?: ((error: unknown) => void) | undefined;
  readonly detailsOpen?: boolean | undefined;
  readonly onDetailsOpenChange?: ((open: boolean) => void) | undefined;
  readonly portalContainer?: HTMLElement | ShadowRoot | null | undefined;
}

export interface ExternalImportActionState {
  readonly model: DerivedExternalImportNotice;
  readonly pending: boolean;
  readonly error: string | undefined;
  readonly detailsOpen: boolean;
  readonly setDetailsOpen: (open: boolean) => void;
  readonly handleCreateCopy: () => void;
}

const FORMAT_COLORS: Readonly<Record<string, string>> = {
  pages: "#e8871e",
  numbers: "#22a559",
  keynote: "#2b7de9",
  odt: "#0d9488",
  ott: "#0d9488",
  ods: "#0d9488",
  ots: "#0d9488",
  odp: "#0d9488",
  otp: "#0d9488",
  docx: "#3b6fe0",
  doc: "#3b6fe0",
  word2003xml: "#3b6fe0",
  rtf: "#3b6fe0",
  xlsx: "#1e9a5f",
  xls: "#1e9a5f",
  xlsb: "#1e9a5f",
  excel2003xml: "#1e9a5f",
  pptx: "#e0612f",
  ppt: "#e0612f",
  pdf: "#d63c3c",
  epub: "#7c3aed",
};

function formatBadgeColor(format: string): string {
  return FORMAT_COLORS[format] ?? "#64748b";
}

function noticeIdentityKey(notice: ExternalImportNotice): string {
  return [
    notice.sourceName,
    notice.sourceFormat,
    notice.targetFormat,
    String(notice.previewOnly),
    notice.displayName,
  ].join("\0");
}

function isPromiseLike(value: unknown): value is PromiseLike<void> {
  return (
    (typeof value === "object" || typeof value === "function") &&
    value !== null &&
    "then" in value &&
    typeof value.then === "function"
  );
}

/** Base UI Dialog Escape listeners on document can miss Shadow DOM retargeted events. */
function useShadowDialogEscape(
  open: boolean,
  close: () => void,
  portalContainer: HTMLElement | ShadowRoot | null | undefined,
): void {
  const closeRef = useRef(close);
  closeRef.current = close;
  useEffect(() => {
    if (!open || !portalContainer) return;
    const root =
      portalContainer instanceof ShadowRoot
        ? portalContainer
        : portalContainer.getRootNode();
    if (!(root instanceof ShadowRoot)) return;
    const onKeyDown = (event: Event) => {
      if (!(event instanceof KeyboardEvent)) return;
      if (event.key !== "Escape" || event.defaultPrevented) return;
      if (event.isComposing || event.keyCode === 229) return;
      const target = event.composedPath?.()[0] ?? event.target;
      if (
        target instanceof Element &&
        target.matches(":is(select, input):open")
      ) {
        return;
      }
      event.preventDefault();
      event.stopPropagation();
      closeRef.current();
    };
    root.addEventListener("keydown", onKeyDown, true);
    return () => root.removeEventListener("keydown", onKeyDown, true);
  }, [open, portalContainer]);
}

export function InfoCircleIcon() {
  return (
    <svg
      width="12"
      height="12"
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.45"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <circle cx="8" cy="8" r="6.25" />
      <line x1="8" y1="7.25" x2="8" y2="11" />
      <circle cx="8" cy="4.9" r="0.6" fill="currentColor" stroke="none" />
    </svg>
  );
}

function DismissIcon() {
  return (
    <svg
      width="12"
      height="12"
      viewBox="0 0 16 16"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.6"
      strokeLinecap="round"
      aria-hidden="true"
    >
      <path d="M4 4l8 8M12 4l-8 8" />
    </svg>
  );
}

function FormatDocumentIcon({ format }: { readonly format: string }) {
  const color = formatBadgeColor(format);
  return (
    <svg
      width="44"
      height="44"
      viewBox="0 0 44 44"
      fill="none"
      aria-hidden="true"
    >
      <rect width="44" height="44" rx="10" fill={color} fillOpacity="0.12" />
      <path
        d="M25.5 10.5H15.75A2.25 2.25 0 0 0 13.5 12.75v18.5a2.25 2.25 0 0 0 2.25 2.25h12.5a2.25 2.25 0 0 0 2.25-2.25V15.5l-5-5Z"
        fill={color}
      />
      <path
        d="M25.5 10.5v3.5a1.5 1.5 0 0 0 1.5 1.5h3.5"
        fill="#ffffff"
        fillOpacity="0.32"
      />
      <line
        x1="17.75"
        y1="21"
        x2="26.25"
        y2="21"
        stroke="#ffffff"
        strokeWidth="1.8"
        strokeLinecap="round"
      />
      <line
        x1="17.75"
        y1="25"
        x2="26.25"
        y2="25"
        stroke="#ffffff"
        strokeWidth="1.8"
        strokeLinecap="round"
        strokeOpacity="0.9"
      />
      <line
        x1="17.75"
        y1="29"
        x2="22.75"
        y2="29"
        stroke="#ffffff"
        strokeWidth="1.8"
        strokeLinecap="round"
        strokeOpacity="0.8"
      />
    </svg>
  );
}

function ConversionArrowIcon() {
  return (
    <svg
      width="20"
      height="20"
      viewBox="0 0 20 20"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.5"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <line x1="3.5" y1="10" x2="16.5" y2="10" />
      <polyline points="12,5.5 16.5,10 12,14.5" />
    </svg>
  );
}

export function useExternalImportAction({
  notice,
  locale,
  onCreateEditableCopy,
  creatingCopy,
  actionLabel,
  pendingLabel,
  copyError,
  onCreateEditableCopyError,
  detailsOpen,
  onDetailsOpenChange,
  portalContainer,
}: UseExternalImportActionOptions): ExternalImportActionState {
  const mountedRef = useRef(true);
  const inFlightRef = useRef(false);
  const requestSeqRef = useRef(0);
  const [internalPending, setInternalPending] = useState(false);
  const [internalError, setInternalError] = useState<string | undefined>();
  const [internalDetailsOpen, setInternalDetailsOpen] = useState(false);

  const noticeKey = noticeIdentityKey(notice);
  const previousNoticeKeyRef = useRef(noticeKey);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      requestSeqRef.current += 1;
      inFlightRef.current = false;
    };
  }, []);

  useEffect(() => {
    if (previousNoticeKeyRef.current === noticeKey) return;
    previousNoticeKeyRef.current = noticeKey;
    requestSeqRef.current += 1;
    inFlightRef.current = false;
    setInternalPending(false);
    setInternalError(undefined);
    setInternalDetailsOpen(false);
  }, [noticeKey]);

  const resolvedDetailsOpen =
    detailsOpen !== undefined ? detailsOpen : internalDetailsOpen;
  const setDetailsOpen = (next: boolean): void => {
    if (detailsOpen === undefined) {
      setInternalDetailsOpen(next);
    }
    onDetailsOpenChange?.(next);
  };

  useShadowDialogEscape(
    resolvedDetailsOpen,
    () => setDetailsOpen(false),
    portalContainer,
  );

  const model = deriveExternalImportNoticeModel(notice, {
    locale,
    hasCreateEditableCopy: onCreateEditableCopy !== undefined,
    actionLabel,
    pendingLabel,
  });

  const isPendingControlled = creatingCopy !== undefined;
  const pending = isPendingControlled ? creatingCopy : internalPending;
  const error = copyError ?? internalError;

  const handleFailure = (failure: unknown, seq: number): void => {
    if (!mountedRef.current || seq !== requestSeqRef.current) return;
    inFlightRef.current = false;
    if (!isPendingControlled) {
      setInternalPending(false);
    }
    const rawMessage =
      failure instanceof Error ? failure.message : String(failure);
    const fallback =
      locale === "zh-CN"
        ? "创建可编辑副本失败。"
        : "Failed to create editable copy.";
    setInternalError(rawMessage || fallback);
    onCreateEditableCopyError?.(failure);
  };

  const handleCreateCopy = (): void => {
    if (!model.canCreateEditableCopy || !onCreateEditableCopy) return;
    if (inFlightRef.current || creatingCopy) return;
    inFlightRef.current = true;
    const seq = requestSeqRef.current;
    setInternalError(undefined);
    if (!isPendingControlled) {
      setInternalPending(true);
    }
    try {
      const outcome = onCreateEditableCopy(notice);
      if (isPromiseLike(outcome)) {
        Promise.resolve(outcome).then(
          () => {
            if (!mountedRef.current || seq !== requestSeqRef.current) return;
            inFlightRef.current = false;
            if (!isPendingControlled) {
              setInternalPending(false);
            }
          },
          (failure: unknown) => {
            handleFailure(failure, seq);
          },
        );
      } else {
        inFlightRef.current = false;
        if (!isPendingControlled) {
          setInternalPending(false);
        }
      }
    } catch (failure: unknown) {
      handleFailure(failure, seq);
    }
  };

  return {
    model,
    pending,
    error,
    detailsOpen: resolvedDetailsOpen,
    setDetailsOpen,
    handleCreateCopy,
  };
}

export interface FormatConversionCardProps {
  readonly notice: ExternalImportNotice;
  readonly model: DerivedExternalImportNotice;
  readonly theme?: Theme | undefined;
  readonly pending: boolean;
  readonly error?: string | undefined;
  readonly onCreateCopy: () => void;
}

export function FormatConversionCard({
  notice,
  model,
  theme,
  pending,
  error,
  onCreateCopy,
}: FormatConversionCardProps) {
  const [hovered, setHovered] = useState<NoticeControlId | null>(null);
  const tokens = getImportNoticeTokens(theme);
  const styles = createImportNoticeStyles(tokens, hovered);
  const hoverHandlers = (id: NoticeControlId) => ({
    onMouseEnter: () => setHovered(id),
    onMouseLeave: () => setHovered((cur) => (cur === id ? null : cur)),
  });
  const sourceExt = model.sourceExtensionLabel || model.sourceFormatLabel;

  return (
    <>
      <div style={styles.dialogHeader}>
        <Dialog.Title
          className="wasmoffice-dialog-title"
          style={styles.dialogTitle}
        >
          {model.dialogTitle}
        </Dialog.Title>
        <Dialog.Close
          aria-label={model.closeLabel}
          style={styles.dialogCloseButton}
          {...hoverHandlers("dismiss")}
        >
          <DismissIcon />
        </Dialog.Close>
      </div>

      <div style={styles.hero} data-convertible={String(model.isConvertible)}>
        <div style={styles.heroFormat}>
          <FormatDocumentIcon format={notice.sourceFormat} />
          <span style={styles.heroExt}>{sourceExt}</span>
        </div>
        {model.isConvertible && (
          <>
            <span style={styles.heroArrow}>
              <ConversionArrowIcon />
            </span>
            <div style={styles.heroFormat}>
              <FormatDocumentIcon format={notice.targetFormat} />
              <span style={styles.heroExt}>{model.targetExtensionLabel}</span>
            </div>
          </>
        )}
      </div>

      <Dialog.Description style={styles.dialogHint}>
        {model.dialogHint}
      </Dialog.Description>

      {model.differences.length > 0 && (
        <details style={styles.diffDetails}>
          <summary style={styles.diffSummary}>
            {model.differencesSummary}
          </summary>
          <ul style={styles.diffList}>
            {model.differences.map((item, idx) => (
              <li key={`${item.kind}-${idx}`} style={styles.diffItem}>
                <span
                  aria-hidden="true"
                  style={styles.diffDot(item.severity)}
                />
                <span style={styles.diffText}>
                  {item.label ? (
                    <strong style={styles.diffLabel}>{item.label}</strong>
                  ) : null}
                  {item.label ? " · " : ""}
                  {item.message}
                </span>
              </li>
            ))}
          </ul>
        </details>
      )}

      {error && (
        <p role="alert" style={styles.dialogError}>
          {error}
        </p>
      )}

      <div className="wasmoffice-dialog-actions" style={styles.dialogFooter}>
        <Dialog.Close
          style={styles.secondaryButton}
          {...hoverHandlers("close")}
        >
          {model.closeLabel}
        </Dialog.Close>
        {model.canCreateEditableCopy && (
          <button
            type="button"
            data-wasmoffice-action="create-editable-copy"
            aria-busy={pending}
            disabled={pending}
            onClick={onCreateCopy}
            style={styles.dialogPrimaryButton(pending)}
            {...hoverHandlers("dialog-primary")}
          >
            {pending ? model.pendingLabel : model.actionLabel}
          </button>
        )}
      </div>
    </>
  );
}

export function ExternalImportNoticeDialog({
  notice,
  open,
  onOpenChange,
  locale,
  theme,
  onCreateEditableCopy,
  creatingCopy,
  actionLabel,
  pendingLabel,
  copyError,
  onCreateEditableCopyError,
  portalContainer,
}: ExternalImportNoticeDialogProps) {
  const action = useExternalImportAction({
    notice,
    locale,
    onCreateEditableCopy,
    creatingCopy,
    actionLabel,
    pendingLabel,
    copyError,
    onCreateEditableCopyError,
    detailsOpen: open,
    onDetailsOpenChange: onOpenChange,
    portalContainer,
  });
  const tokens = getImportNoticeTokens(theme);
  const styles = createImportNoticeStyles(tokens, null);

  return (
    <Dialog.Root open={open} onOpenChange={action.setDetailsOpen}>
      <Dialog.Portal
        {...(portalContainer !== undefined
          ? { container: portalContainer }
          : {})}
      >
        <Dialog.Backdrop
          className="wasmoffice-backdrop"
          style={styles.backdrop}
        />
        <Dialog.Popup
          className="wasmoffice-dialog"
          data-theme={theme}
          style={styles.dialog}
          onKeyDown={(event) => {
            if (event.key !== "Escape" || event.defaultPrevented) return;
            if (
              event.nativeEvent.isComposing ||
              event.nativeEvent.keyCode === 229
            ) {
              return;
            }
            event.preventDefault();
            event.stopPropagation();
            action.setDetailsOpen(false);
          }}
        >
          <FormatConversionCard
            notice={notice}
            model={action.model}
            theme={theme}
            pending={action.pending}
            error={open ? action.error : undefined}
            onCreateCopy={action.handleCreateCopy}
          />
        </Dialog.Popup>
      </Dialog.Portal>
    </Dialog.Root>
  );
}
