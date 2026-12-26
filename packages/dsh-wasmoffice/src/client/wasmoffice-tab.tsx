import { useMemo, useState, type ReactElement } from "react";
import { inferLiveFormat, type LiveDocumentEntry } from "../live-protocol.js";
import { DocumentCanvas } from "./document-canvas.js";
import {
  fileAddressBasename,
  parseFileAddress,
  type TabInfoSnapshot,
} from "./dsh-client-types.js";
import {
  IconDocument,
  IconFormatBadge,
  IconHistory,
  IconRefresh,
} from "./icons.js";
import { useWasmOfficeLive } from "./live-store.js";

export interface WasmOfficeTabInjected {
  readonly t: (key: string) => string;
  readonly getLocale?: (() => string | undefined) | undefined;
  readonly sessionId?: string | undefined;
  readonly useTabInfo: () => TabInfoSnapshot;
}

function formatTime(iso: string | undefined): string {
  if (!iso) return "";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  return date.toTimeString().slice(0, 8);
}

/** Tab chip renderer showing filename and pulsing indicator while editing. */
export function WasmOfficeTabTitle(props: {
  readonly t: (key: string) => string;
  readonly getLocale?: (() => string | undefined) | undefined;
  readonly sessionId?: string | undefined;
  readonly useTabInfo: () => TabInfoSnapshot;
}): ReactElement {
  const { tab } = props.useTabInfo();
  const parsed = parseFileAddress(tab.contentId);
  const sid = parsed?.scope === "session" ? parsed.sessionId : props.sessionId;
  const { snapshot } = useWasmOfficeLive(sid);
  const activeDoc = snapshot?.documents.find(
    (doc) => doc.key === snapshot.activeDocumentKey,
  );
  const format =
    parsed?.scope === "session"
      ? inferLiveFormat(parsed.path)
      : activeDoc?.format;
  const title =
    parsed?.scope === "session"
      ? fileAddressBasename(tab.contentId)
      : (activeDoc?.name ?? props.t("tabTitle"));
  const editing = snapshot?.status === "editing";
  return (
    <span className="wo-dsh-tab-chip">
      {editing ? (
        <span
          className="wo-dsh-dot is-pulsing"
          style={{ color: "#f59e0b" }}
          aria-hidden="true"
        />
      ) : (
        <span className="wo-dsh-tab-chip-icon" aria-hidden="true">
          <IconFormatBadge format={format} size={14} />
        </span>
      )}
      <span className="wo-dsh-tab-chip-text">{title}</span>
    </span>
  );
}

/** Standardized DSH right-sidebar tab body backed by WasmOffice React UI. */
export function WasmOfficeTabBody(props: WasmOfficeTabInjected): ReactElement {
  const { tab } = props.useTabInfo();
  const { t } = props;
  const parsed = parseFileAddress(tab.contentId);
  const sessionId =
    parsed?.scope === "session" ? parsed.sessionId : props.sessionId;
  const { snapshot, refresh } = useWasmOfficeLive(sessionId);
  const [selectedKey, setSelectedKey] = useState<string | null>(null);
  const [timelineOpen, setTimelineOpen] = useState(false);

  const fileBackedDoc = useMemo<LiveDocumentEntry | undefined>(() => {
    if (parsed?.scope !== "session") return undefined;
    const format = inferLiveFormat(parsed.path);
    if (!format) return undefined;
    const key = `file:${parsed.path}`;
    const existing = snapshot?.documents.find(
      (doc) =>
        doc.key === key ||
        (doc.relativePath !== undefined &&
          (parsed.path === doc.relativePath ||
            parsed.path.endsWith(`/${doc.relativePath}`))),
    );
    if (existing) {
      return {
        ...existing,
        key,
        relativePath: parsed.path,
      };
    }
    return {
      key,
      kind: "file",
      format,
      name: fileAddressBasename(tab.contentId),
      relativePath: parsed.path,
      revision: 0,
      updatedAt: "",
    };
  }, [parsed, snapshot?.documents, tab.contentId]);

  const activeDoc = useMemo<LiveDocumentEntry | undefined>(() => {
    if (selectedKey) {
      const picked = snapshot?.documents.find((d) => d.key === selectedKey);
      if (picked) return picked;
    }
    if (fileBackedDoc) return fileBackedDoc;
    if (!snapshot) return undefined;
    return (
      snapshot.documents.find((d) => d.key === snapshot.activeDocumentKey) ??
      snapshot.documents[0]
    );
  }, [fileBackedDoc, selectedKey, snapshot]);

  const status = snapshot?.status ?? "idle";
  const activity = snapshot?.activity;
  const totalPlanned = activity?.stepTotal ?? activeDoc?.totalPlannedPages ?? 0;
  const currentStep = activity?.stepIndex ?? activeDoc?.slideCount ?? 0;
  const progressPct =
    totalPlanned > 0
      ? Math.max(
          0,
          Math.min(100, Math.round((currentStep / totalPlanned) * 100)),
        )
      : undefined;

  const canRenderCanvas =
    sessionId !== undefined &&
    activeDoc !== undefined &&
    (activeDoc.kind === "file" || (activeDoc.slideCount ?? 0) > 0);

  const stepCount = snapshot?.timeline.length ?? 0;

  return (
    <div className="wo-dsh-root">
      {status === "editing" && progressPct !== undefined && (
        <div className="wo-dsh-progress">
          <div
            className="wo-dsh-progress-bar"
            style={{ width: `${progressPct}%` }}
          />
        </div>
      )}

      {canRenderCanvas ? (
        <DocumentCanvas
          sessionId={sessionId}
          documentKey={activeDoc.key}
          relativePath={activeDoc.relativePath}
          format={activeDoc.format}
          name={activeDoc.name}
          revision={activeDoc.revision}
          status={status}
          activity={activity}
          lastChangeSummary={activeDoc.lastChangeSummary}
          activePageIndex={activeDoc.activePageIndex}
          targetLocation={activeDoc.targetLocation}
          documents={fileBackedDoc ? [] : (snapshot?.documents ?? [])}
          onSelectDocument={(key) => setSelectedKey(key || null)}
          timelineOpen={timelineOpen}
          onToggleTimeline={() => setTimelineOpen((open) => !open)}
          stepCount={stepCount}
          onRefresh={refresh}
          locale={props.getLocale?.()}
          t={t}
        />
      ) : (
        <div className="wo-dsh-stage">
          <div className="wo-dsh-overlay">
            <span className="wo-dsh-empty-icon">
              <IconDocument size={22} />
            </span>
            <div className="wo-dsh-empty-title">{t("emptyTitle")}</div>
            <div className="wo-dsh-empty-hint">
              {activity?.label ?? t("emptyHint")}
            </div>
            <div className="wo-dsh-empty-actions">
              {stepCount > 0 && (
                <button
                  type="button"
                  className="wo-dsh-btn"
                  onClick={() => setTimelineOpen((open) => !open)}
                >
                  <IconHistory size={12} />
                  <span>
                    {t("timelineToggle")} ({stepCount})
                  </span>
                </button>
              )}
              <button type="button" className="wo-dsh-btn" onClick={refresh}>
                <IconRefresh size={12} />
                <span>{t("refresh")}</span>
              </button>
            </div>
          </div>
        </div>
      )}

      {timelineOpen && (
        <div
          className="wo-dsh-timeline"
          role="dialog"
          aria-label={t("timelineToggle")}
        >
          <div className="wo-dsh-tl-head">
            <span>{t("timelineToggle")}</span>
            <span className="wo-dsh-tl-count">{stepCount}</span>
          </div>
          {!snapshot || snapshot.timeline.length === 0 ? (
            <div className="wo-dsh-tl-empty">{t("timelineEmpty")}</div>
          ) : (
            [...snapshot.timeline].reverse().map((item) => (
              <div key={item.id} className="wo-dsh-tl-item">
                <span
                  className={`wo-dsh-dot${item.status === "running" ? " is-pulsing" : ""}`}
                  style={{
                    marginTop: "5px",
                    color:
                      item.status === "running"
                        ? "#f59e0b"
                        : item.status === "error"
                          ? "#ef4444"
                          : "#10b981",
                  }}
                />
                <div className="wo-dsh-tl-body">
                  <div className="wo-dsh-tl-label">{item.label}</div>
                  {item.summary && (
                    <div className="wo-dsh-tl-summary">{item.summary}</div>
                  )}
                </div>
                <span className="wo-dsh-tl-time">
                  {formatTime(item.finishedAt ?? item.startedAt)}
                </span>
              </div>
            ))
          )}
        </div>
      )}
    </div>
  );
}
