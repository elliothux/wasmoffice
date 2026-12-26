import { useEffect, useRef, useState } from "react";
import {
  compareCollabSeq,
  formatCollabSeq,
  type CollaborationSnapshot,
} from "./types.js";

/** Primary synchronization state derived independently from file-save state. */
export type DerivedCollaborationSyncState =
  | "revoked"
  | "error"
  | "offline"
  | "local-unsaved"
  | "journaled-local"
  | "pending-ack"
  | "synced";

/** Independent durability and save state summary for status display and leave guards. */
export interface DerivedCollaborationStatus {
  readonly syncState: DerivedCollaborationSyncState;
  readonly label: string;
  readonly hasLocalUnsaved: boolean;
  readonly hasJournaledLocal: boolean;
  readonly hasPendingAck: boolean;
  readonly hasFileSaved: boolean;
  readonly fileSavedLabel: string | null;
  readonly fileSavedBehind: boolean;
  readonly hasUnpersistedEdits: boolean;
  readonly isRevokedOrError: boolean;
  readonly announcementKey: string;
  readonly announcementText: string;
}

/** Derive distinct collaboration durability credentials without conflating sync and file save. */
export function deriveCollaborationStatus(
  snapshot: CollaborationSnapshot,
): DerivedCollaborationStatus {
  const hasLocalUnsaved = (snapshot.localUnsavedCount ?? 0) > 0;
  const hasJournaledLocal =
    (snapshot.journaledLocalCount ?? 0) > 0 ||
    compareCollabSeq(snapshot.journalSeq, snapshot.serverSeq) > 0;
  const hasPendingAck = snapshot.pendingCount > 0;
  const hasFileSaved =
    snapshot.fileVersion !== undefined ||
    compareCollabSeq(snapshot.savedSeq, 0n) > 0;
  const fileSavedBehind =
    hasFileSaved &&
    (compareCollabSeq(snapshot.serverSeq, snapshot.savedSeq) > 0 ||
      compareCollabSeq(snapshot.journalSeq, snapshot.savedSeq) > 0 ||
      hasPendingAck ||
      hasLocalUnsaved);

  const fileSavedLabel = hasFileSaved
    ? `File saved${snapshot.fileVersion ? ` ${snapshot.fileVersion}` : ""} (seq ${formatCollabSeq(snapshot.savedSeq)})`
    : null;

  const isRevoked = snapshot.connectionState === "revoked";
  const isError =
    snapshot.connectionState === "error" || snapshot.error !== null;
  const isOffline =
    snapshot.connectionState === "offline" ||
    snapshot.connectionState === "disconnected" ||
    snapshot.connectionState === "reconnecting";

  let syncState: DerivedCollaborationSyncState;
  let label: string;
  if (isRevoked) {
    syncState = "revoked";
    label = "Access revoked";
  } else if (isError) {
    syncState = "error";
    label = snapshot.error ? `Error: ${snapshot.error.code}` : "Sync error";
  } else if (isOffline) {
    syncState = "offline";
    label =
      snapshot.connectionState === "reconnecting"
        ? "Reconnecting"
        : snapshot.connectionState === "disconnected"
          ? "Disconnected"
          : "Offline";
  } else if (hasPendingAck) {
    syncState = "pending-ack";
    label = `Pending confirmation (${snapshot.pendingCount})`;
  } else if (hasLocalUnsaved) {
    syncState = "local-unsaved";
    label = "Local unsaved changes";
  } else if (hasJournaledLocal) {
    syncState = "journaled-local";
    label = "Journaled locally";
  } else {
    syncState = "synced";
    label = snapshot.connectionState === "connecting" ? "Connecting" : "Synced";
  }

  const hasUnpersistedEdits =
    hasLocalUnsaved || hasJournaledLocal || hasPendingAck;
  const announcementKey = [
    syncState,
    snapshot.connectionState,
    snapshot.pendingCount,
    hasLocalUnsaved ? 1 : 0,
    hasJournaledLocal ? 1 : 0,
    snapshot.fileVersion ?? "",
    formatCollabSeq(snapshot.savedSeq),
    snapshot.error?.code ?? "",
  ].join("|");

  const announcementParts = [label];
  if (isOffline && hasPendingAck) {
    announcementParts.push(`${snapshot.pendingCount} pending`);
  }
  if (fileSavedLabel) {
    announcementParts.push(fileSavedLabel);
  }
  if (isRevoked && snapshot.error?.message) {
    announcementParts.push(snapshot.error.message);
  }

  return {
    syncState,
    label,
    hasLocalUnsaved,
    hasJournaledLocal,
    hasPendingAck,
    hasFileSaved,
    fileSavedLabel,
    fileSavedBehind,
    hasUnpersistedEdits,
    isRevokedOrError: isRevoked || isError,
    announcementKey,
    announcementText: announcementParts.join(". "),
  };
}

export interface CollaborationStatusBarProps {
  readonly snapshot: CollaborationSnapshot;
  readonly onExportLocalCopy?: (() => void) | undefined;
  readonly onRetryConnect?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

/**
 * Displays distinct collaboration persistence states independently
 * (local-unsaved, journaled-local, pending-ack count, synced, file-saved
 * version + savedSeq, offline, revoked/error) and announces discrete status
 * transitions only via `aria-live="polite"`.
 */
export function CollaborationStatusBar({
  snapshot,
  onExportLocalCopy,
  onRetryConnect,
  label = "Collaboration status",
  className,
}: CollaborationStatusBarProps) {
  const derived = deriveCollaborationStatus(snapshot);
  const lastKeyRef = useRef<string>("");
  const [liveAnnouncement, setLiveAnnouncement] = useState<string>("");

  useEffect(() => {
    if (lastKeyRef.current !== derived.announcementKey) {
      lastKeyRef.current = derived.announcementKey;
      setLiveAnnouncement(derived.announcementText);
    }
  }, [derived.announcementKey, derived.announcementText]);

  const classes = className
    ? `wasmoffice-collab-status-bar ${className}`
    : "wasmoffice-collab-status-bar";

  return (
    <div
      role="status"
      aria-label={label}
      className={classes}
      data-collab-connection={snapshot.connectionState}
      data-collab-sync-state={derived.syncState}
      data-collab-pending-count={snapshot.pendingCount}
      data-collab-read-only={snapshot.readOnly ? "true" : "false"}
    >
      <span
        className="wasmoffice-collab-status-primary"
        data-collab-badge={derived.syncState}
      >
        {derived.label}
      </span>

      {derived.hasLocalUnsaved ? (
        <span
          className="wasmoffice-collab-status-badge"
          data-collab-badge="local-unsaved"
        >
          Local unsaved
          {snapshot.localUnsavedCount !== undefined
            ? ` (${snapshot.localUnsavedCount})`
            : ""}
        </span>
      ) : null}

      {derived.hasJournaledLocal ? (
        <span
          className="wasmoffice-collab-status-badge"
          data-collab-badge="journaled-local"
        >
          Journaled locally (seq {formatCollabSeq(snapshot.journalSeq)})
        </span>
      ) : null}

      {derived.hasPendingAck ? (
        <span
          className="wasmoffice-collab-status-badge"
          data-collab-badge="pending-ack"
        >
          Pending ack: {snapshot.pendingCount}
        </span>
      ) : null}

      {derived.hasFileSaved && derived.fileSavedLabel ? (
        <span
          className="wasmoffice-collab-status-badge"
          data-collab-badge="file-saved"
          data-collab-file-behind={derived.fileSavedBehind ? "true" : "false"}
        >
          {derived.fileSavedLabel}
          {derived.fileSavedBehind ? " (newer edits pending)" : ""}
        </span>
      ) : null}

      {snapshot.readOnly && snapshot.connectionState !== "revoked" ? (
        <span
          className="wasmoffice-collab-status-badge"
          data-collab-badge="read-only"
        >
          Read only
        </span>
      ) : null}

      {derived.isRevokedOrError ? (
        <span role="alert" className="wasmoffice-collab-status-alert">
          {snapshot.error?.message ??
            (snapshot.connectionState === "revoked"
              ? "Your access to this document was revoked. Writes are stopped."
              : "Collaboration encountered an error.")}
        </span>
      ) : null}

      {derived.isRevokedOrError && onExportLocalCopy ? (
        <button
          type="button"
          className="wasmoffice-collab-status-action"
          onClick={onExportLocalCopy}
        >
          Export local copy
        </button>
      ) : null}

      {derived.syncState === "offline" && onRetryConnect ? (
        <button
          type="button"
          className="wasmoffice-collab-status-action"
          onClick={onRetryConnect}
        >
          Reconnect
        </button>
      ) : null}

      {derived.hasUnpersistedEdits && derived.syncState === "offline" ? (
        <span
          className="wasmoffice-collab-leave-hint"
          data-collab-leave-warning="true"
        >
          Unpersisted edits remain local until reconnected
        </span>
      ) : null}

      <output
        aria-live="polite"
        aria-atomic="true"
        className="wasmoffice-collab-sr-only"
        data-collab-live-announcement=""
        style={{
          position: "absolute",
          width: "1px",
          height: "1px",
          padding: 0,
          margin: "-1px",
          overflow: "hidden",
          clipPath: "inset(50%)",
          whiteSpace: "nowrap",
          border: 0,
        }}
      >
        {liveAnnouncement}
      </output>
    </div>
  );
}
