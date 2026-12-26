import { useCallback, useEffect, useRef, useState } from "react";
import type {
  CustomObjectCommandQueue,
  CustomObjectDoubleClickOutcome,
  CustomObjectHost,
  CustomObjectInfo,
  CustomObjectSessionAdapter,
} from "@wasmoffice/web-core/custom-objects";

export interface CustomObjectHostProps {
  readonly objects: readonly CustomObjectInfo[];
  readonly host: CustomObjectHost;
  readonly adapter: CustomObjectSessionAdapter;
  readonly queue: CustomObjectCommandQueue;
  readonly selectedObjectId?: string | undefined;
  readonly onSelect?: ((objectId: string) => void) | undefined;
  readonly onOutcome?:
    ((outcome: CustomObjectDoubleClickOutcome) => void) | undefined;
  readonly onError?: ((error: unknown) => void) | undefined;
  readonly className?: string | undefined;
  readonly label?: string | undefined;
}

/** Renders registered custom objects with safe fallback indicators and double-click queued plugin editing. */
export function CustomObjectHostView({
  objects,
  host,
  adapter,
  queue,
  selectedObjectId,
  onSelect,
  onOutcome,
  onError,
  className,
  label = "Custom objects",
}: CustomObjectHostProps) {
  const [busyObjectId, setBusyObjectId] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const activeAbortRef = useRef<AbortController | null>(null);

  useEffect(() => {
    return () => {
      activeAbortRef.current?.abort();
      activeAbortRef.current = null;
    };
  }, []);

  const openEditor = useCallback(
    async (object: CustomObjectInfo) => {
      activeAbortRef.current?.abort();
      const controller = new AbortController();
      activeAbortRef.current = controller;
      setBusyObjectId(object.objectId);
      setNotice(null);
      setErrorMessage(null);
      try {
        const outcome = await host.handleDoubleClick(object, adapter, queue, {
          signal: controller.signal,
        });
        if (controller.signal.aborted) return;
        if (outcome.status === "missing-plugin") {
          setNotice(
            `No plugin registered for ${outcome.namespace}; showing fallback preview.`,
          );
        } else if (outcome.status === "cancelled") {
          setNotice(`Edit cancelled for ${outcome.objectId}.`);
        } else {
          setNotice(`Updated ${outcome.result.object.objectId}.`);
        }
        onOutcome?.(outcome);
      } catch (error: unknown) {
        if (controller.signal.aborted) return;
        setErrorMessage(error instanceof Error ? error.message : String(error));
        onError?.(error);
      } finally {
        if (activeAbortRef.current === controller) {
          activeAbortRef.current = null;
          setBusyObjectId(null);
        }
      }
    },
    [adapter, host, onError, onOutcome, queue],
  );

  const classes = className
    ? `wasmoffice-custom-object-host ${className}`
    : "wasmoffice-custom-object-host";

  return (
    <section
      aria-label={label}
      className={classes}
      data-format={adapter.format}
    >
      <ul className="wasmoffice-custom-object-list">
        {objects.map((object) => {
          const plugin = host.getPlugin(object.namespace);
          const selected = object.objectId === selectedObjectId;
          const busy = object.objectId === busyObjectId;
          return (
            <li
              key={`${object.namespace}:${object.objectId}`}
              className="wasmoffice-custom-object-item"
              data-namespace={object.namespace}
              data-object-id={object.objectId}
              data-plugin-available={plugin ? "true" : "false"}
              data-selected={selected ? "true" : undefined}
              data-busy={busy ? "true" : undefined}
              tabIndex={0}
              onClick={() => onSelect?.(object.objectId)}
              onDoubleClick={() => {
                void openEditor(object);
              }}
              onKeyDown={(event) => {
                if (event.key === "Enter" || event.key === "F2") {
                  event.preventDefault();
                  void openEditor(object);
                }
              }}
            >
              <span className="wasmoffice-custom-object-id">
                {object.objectId}
              </span>
              <span className="wasmoffice-custom-object-ns">
                {object.namespace}@{object.version}
              </span>
              <span className="wasmoffice-custom-object-status">
                {plugin ? "Editable" : "Fallback preview"}
              </span>
            </li>
          );
        })}
      </ul>
      {notice ? (
        <div
          role="status"
          aria-live="polite"
          className="wasmoffice-custom-object-notice"
        >
          {notice}
        </div>
      ) : null}
      {errorMessage ? (
        <div role="alert" className="wasmoffice-custom-object-error">
          {errorMessage}
        </div>
      ) : null}
    </section>
  );
}
