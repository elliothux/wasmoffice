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
  defineComponent,
  h,
  onBeforeUnmount,
  onMounted,
  shallowRef,
  watchEffect,
} from "vue";
import { createVueWidgetComponent } from "../editor-bridge.js";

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
  createVueWidgetComponent<CollaborationStatusBarProps>(
    "WasmOfficeCollaborationStatusBar",
    ReactCollaborationStatusBar,
    ["snapshot", "onExportLocalCopy", "onRetryConnect", "label", "className"],
  );

export const CollaborationPresenceBar =
  createVueWidgetComponent<CollaborationPresenceBarProps>(
    "WasmOfficeCollaborationPresenceBar",
    ReactCollaborationPresenceBar,
    [
      "peers",
      "overflowPeerCount",
      "followingReplicaId",
      "sharePresence",
      "canReturnToLocation",
      "maxVisiblePeers",
      "onFollow",
      "onStopFollowing",
      "onReturnToLocation",
      "onSharePresenceChange",
      "onOverflowClick",
      "label",
      "className",
    ],
  );

export const CollaborationConflictPanel =
  createVueWidgetComponent<CollaborationConflictPanelProps>(
    "WasmOfficeCollaborationConflictPanel",
    ReactCollaborationConflictPanel,
    [
      "conflicts",
      "branches",
      "busyBranchIds",
      "onResolveConflict",
      "onPreviewReapply",
      "onRefreshPreview",
      "onExportLocalCopy",
      "onLocate",
      "label",
      "className",
    ],
  );

export interface CollaborationOverlayHostProps extends Omit<
  ReactCollaborationOverlayHostProps,
  "sourceRef" | "scrollContainerRef"
> {
  readonly sourceRef: ElementRefInput<HTMLCanvasElement>;
  readonly scrollContainerRef?: ElementRefInput<HTMLElement> | undefined;
}

const OVERLAY_PROP_NAMES = [
  "sourceRef",
  "scrollContainerRef",
  "peers",
  "viewport",
  "followingReplicaId",
  "composing",
  "labelMode",
  "collisionX",
  "collisionY",
  "programmaticScrollGraceMs",
  "onStopFollow",
  "onFollowJump",
  "onFrame",
  "renderIndicators",
  "renderClusters",
] as const;

export const CollaborationOverlayHost =
  defineComponent<CollaborationOverlayHostProps>(
    (rawProps) => {
      const hostEl = shallowRef<HTMLDivElement | null>(null);
      let bridge: ReactBridgeHandle<ReactCollaborationOverlayHostProps> | null =
        null;

      const toReactProps = (): ReactCollaborationOverlayHostProps => {
        const scrollContainerRef =
          rawProps.scrollContainerRef !== undefined
            ? toElementRefObject<HTMLElement>(rawProps.scrollContainerRef)
            : undefined;
        return {
          sourceRef: toElementRefObject<HTMLCanvasElement>(rawProps.sourceRef),
          ...(scrollContainerRef !== undefined ? { scrollContainerRef } : {}),
          peers: rawProps.peers,
          viewport: rawProps.viewport,
          followingReplicaId: rawProps.followingReplicaId,
          composing: rawProps.composing,
          labelMode: rawProps.labelMode,
          collisionX: rawProps.collisionX,
          collisionY: rawProps.collisionY,
          programmaticScrollGraceMs: rawProps.programmaticScrollGraceMs,
          onStopFollow: rawProps.onStopFollow,
          onFollowJump: rawProps.onFollowJump,
          onFrame: rawProps.onFrame,
          renderIndicators: rawProps.renderIndicators,
          renderClusters: rawProps.renderClusters,
        };
      };

      onMounted(() => {
        const el = hostEl.value;
        if (!el) return;
        bridge = createReactBridge(el, ReactCollaborationOverlayHost);
        bridge.render(toReactProps());
      });

      watchEffect(() => {
        const props = toReactProps();
        bridge?.render(props);
      });

      onBeforeUnmount(() => {
        bridge?.unmount();
        bridge = null;
      });

      return () => h("div", { ref: hostEl, class: "wasmoffice-vue-overlay" });
    },
    {
      name: "WasmOfficeCollaborationOverlayHost",
      props: [...OVERLAY_PROP_NAMES],
    },
  );
