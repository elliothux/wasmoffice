import type { Component } from "svelte";
import {
  DISCONNECTED_COLLABORATION_SNAPSHOT,
  compareCollabSeq,
  deriveCollaborationStatus,
  formatCollabSeq,
  type CollaborationBranchItem,
  type CollaborationConflictAction,
  type CollaborationConflictCandidate,
  type CollaborationConflictItem,
  type CollaborationConflictKind,
  type CollaborationConflictPanelProps,
  type CollaborationConnectionState,
  type CollaborationErrorInfo,
  type CollaborationFollowStopReason,
  type CollaborationLabelCluster,
  type CollaborationOffscreenIndicator,
  type CollaborationOverlayFrame,
  type CollaborationOverlayHostProps as ReactCollaborationOverlayHostProps,
  type CollaborationOverlayPeer,
  type CollaborationPeerInfo,
  type CollaborationPresenceBarProps,
  type CollaborationRoomEvent,
  type CollaborationRoomLike,
  type CollaborationSnapshot,
  type CollaborationStatusBarProps,
  type CollaborationViewport,
  type DerivedCollaborationStatus,
  type DerivedCollaborationSyncState,
} from "@wasmoffice/react/collaboration";
import type { ElementRefInput } from "@wasmoffice/react/bridge";
import RawCollaborationStatusBar from "./CollaborationStatusBar.svelte";
import RawCollaborationPresenceBar from "./CollaborationPresenceBar.svelte";
import RawCollaborationConflictPanel from "./CollaborationConflictPanel.svelte";
import RawCollaborationOverlayHost from "./CollaborationOverlayHost.svelte";

export {
  useCollaboration,
  type CollaborationSnapshotStore,
} from "./use-collaboration.js";
export {
  DISCONNECTED_COLLABORATION_SNAPSHOT,
  compareCollabSeq,
  deriveCollaborationStatus,
  formatCollabSeq,
};
export type {
  CollaborationBranchItem,
  CollaborationConflictAction,
  CollaborationConflictCandidate,
  CollaborationConflictItem,
  CollaborationConflictKind,
  CollaborationConflictPanelProps,
  CollaborationConnectionState,
  CollaborationErrorInfo,
  CollaborationFollowStopReason,
  CollaborationLabelCluster,
  CollaborationOffscreenIndicator,
  CollaborationOverlayFrame,
  CollaborationOverlayPeer,
  CollaborationPeerInfo,
  CollaborationPresenceBarProps,
  CollaborationRoomEvent,
  CollaborationRoomLike,
  CollaborationSnapshot,
  CollaborationStatusBarProps,
  CollaborationViewport,
  DerivedCollaborationStatus,
  DerivedCollaborationSyncState,
};

export interface CollaborationOverlayHostProps extends Omit<
  ReactCollaborationOverlayHostProps,
  "sourceRef" | "scrollContainerRef"
> {
  readonly sourceRef: ElementRefInput<HTMLCanvasElement>;
  readonly scrollContainerRef?: ElementRefInput<HTMLElement> | undefined;
}

export const CollaborationStatusBar: Component<CollaborationStatusBarProps> =
  RawCollaborationStatusBar;

export const CollaborationPresenceBar: Component<CollaborationPresenceBarProps> =
  RawCollaborationPresenceBar;

export const CollaborationConflictPanel: Component<CollaborationConflictPanelProps> =
  RawCollaborationConflictPanel;

export const CollaborationOverlayHost: Component<CollaborationOverlayHostProps> =
  RawCollaborationOverlayHost;
