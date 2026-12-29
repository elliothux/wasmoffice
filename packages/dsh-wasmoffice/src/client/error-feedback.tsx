import { useEffect, useRef, useState, type ReactElement } from "react";
import type { DshParsedError } from "./error-parser.js";
import { IconAlertCircle, IconCheck, IconCopy, IconRefresh } from "./icons.js";

export interface DshErrorFeedbackProps {
  readonly error: DshParsedError;
  readonly onRetry: () => void;
  readonly t: (key: string) => string;
}

/** Accessible, theme-aware error state card for the DSH preview pane. */
export function DshErrorFeedback(props: DshErrorFeedbackProps): ReactElement {
  const { error, onRetry, t } = props;
  const [copied, setCopied] = useState(false);
  const copyTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current) clearTimeout(copyTimerRef.current);
    };
  }, []);

  const handleCopy = (): void => {
    const clipboard =
      typeof navigator !== "undefined" ? navigator.clipboard : undefined;
    if (!clipboard || typeof clipboard.writeText !== "function") {
      return;
    }
    void clipboard
      .writeText(error.technicalDetails)
      .then(() => {
        setCopied(true);
        if (copyTimerRef.current) clearTimeout(copyTimerRef.current);
        copyTimerRef.current = setTimeout(() => {
          setCopied(false);
          copyTimerRef.current = null;
        }, 2_000);
      })
      .catch(() => {
        /* Ignore clipboard permission errors cleanly. */
      });
  };

  return (
    <div className="wo-dsh-overlay">
      <div className="wo-dsh-error-card" role="alert" aria-live="assertive">
        <div className="wo-dsh-error-icon" aria-hidden="true">
          <IconAlertCircle size={22} />
        </div>
        <div className="wo-dsh-error-title">{t(error.titleKey)}</div>
        {error.fileName ? (
          <div className="wo-dsh-error-file" title={error.fileName}>
            {error.fileName}
          </div>
        ) : null}
        <p className="wo-dsh-error-hint">{t(error.hintKey)}</p>
        <div className="wo-dsh-error-actions">
          <button
            type="button"
            className="wo-dsh-btn wo-dsh-error-btn-primary"
            onClick={onRetry}
          >
            <IconRefresh size={12} />
            <span>{t("errorRetry")}</span>
          </button>
          <button
            type="button"
            className="wo-dsh-btn wo-dsh-error-btn-ghost"
            onClick={handleCopy}
          >
            {copied ? <IconCheck size={12} /> : <IconCopy size={12} />}
            <span>{copied ? t("errorCopied") : t("errorCopyDetails")}</span>
          </button>
        </div>
        <details className="wo-dsh-error-details">
          <summary>{t("errorDetailsToggle")}</summary>
          <pre className="wo-dsh-error-pre">{error.technicalDetails}</pre>
        </details>
      </div>
    </div>
  );
}
