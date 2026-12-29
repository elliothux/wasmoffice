import {
  CollaborationConflictPanel as ReactCollaborationConflictPanel,
  CollaborationOverlayHost as ReactCollaborationOverlayHost,
  CollaborationPresenceBar as ReactCollaborationPresenceBar,
  CollaborationStatusBar as ReactCollaborationStatusBar,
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
import {
  createReactBridge,
  toElementRefObject,
  type ElementRefInput,
  type ReactBridgeHandle,
} from "@wasmoffice/react/bridge";
import {
  createEffect,
  onCleanup,
  onMount,
  type Component,
  type JSX,
} from "solid-js";
import { createSolidWidgetComponent } from "../editor-bridge.js";

export { useCollaboration } from "./use-collaboration.js";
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

export const CollaborationStatusBar =
  createSolidWidgetComponent<CollaborationStatusBarProps>(
    ReactCollaborationStatusBar,
  );

export const CollaborationPresenceBar =
  createSolidWidgetComponent<CollaborationPresenceBarProps>(
    ReactCollaborationPresenceBar,
  );

export const CollaborationConflictPanel =
  createSolidWidgetComponent<CollaborationConflictPanelProps>(
    ReactCollaborationConflictPanel,
  );

export interface CollaborationOverlayHostProps extends Omit<
  ReactCollaborationOverlayHostProps,
  "sourceRef" | "scrollContainerRef"
> {
  readonly sourceRef: ElementRefInput<HTMLCanvasElement>;
  readonly scrollContainerRef?: ElementRefInput<HTMLElement> | undefined;
}

export const CollaborationOverlayHost: Component<
  CollaborationOverlayHostProps
> = (props: CollaborationOverlayHostProps): JSX.Element => {
  if (typeof document === "undefined") {
    return null;
  }

  const host = document.createElement("div");
  host.className = "wasmoffice-solid-overlay";
  let bridge: ReactBridgeHandle<ReactCollaborationOverlayHostProps> | null =
    null;

  const toReactProps = (): ReactCollaborationOverlayHostProps => {
    const scrollContainerRef =
      props.scrollContainerRef !== undefined
        ? toElementRefObject<HTMLElement>(props.scrollContainerRef)
        : undefined;
    return {
      sourceRef: toElementRefObject<HTMLCanvasElement>(props.sourceRef),
      ...(scrollContainerRef !== undefined ? { scrollContainerRef } : {}),
      peers: props.peers,
      viewport: props.viewport,
      followingReplicaId: props.followingReplicaId,
      composing: props.composing,
      labelMode: props.labelMode,
      collisionX: props.collisionX,
      collisionY: props.collisionY,
      programmaticScrollGraceMs: props.programmaticScrollGraceMs,
      onStopFollow: props.onStopFollow,
      onFollowJump: props.onFollowJump,
      onFrame: props.onFrame,
      renderIndicators: props.renderIndicators,
      renderClusters: props.renderClusters,
    };
  };

  onMount(() => {
    bridge = createReactBridge(host, ReactCollaborationOverlayHost);
    bridge.render(toReactProps());
  });

  createEffect(() => {
    const next = toReactProps();
    bridge?.render(next);
  });

  onCleanup(() => {
    bridge?.unmount();
    bridge = null;
  });

  return host;
};
