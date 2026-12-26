import {
  useEffect,
  useRef,
  useState,
  type ReactNode,
  type RefObject,
} from "react";
import {
  CollaborationOverlay,
  type CollaborationFollowStopReason,
  type CollaborationLabelCluster,
  type CollaborationOffscreenIndicator,
  type CollaborationOverlayFrame,
  type CollaborationOverlayPeer,
  type CollaborationReturnLocation,
  type CollaborationViewport,
  type FollowEventTarget,
} from "@wasmoffice/web-core/collaboration-overlay";

export interface CollaborationOverlayHostProps {
  readonly sourceRef: RefObject<HTMLCanvasElement | null>;
  readonly scrollContainerRef?: RefObject<FollowEventTarget | null> | undefined;
  readonly peers: readonly CollaborationOverlayPeer[];
  readonly viewport: CollaborationViewport;
  readonly followingReplicaId?: string | null | undefined;
  readonly composing?: boolean | undefined;
  readonly labelMode?: "canvas" | "dom" | "none" | undefined;
  readonly collisionX?: number | undefined;
  readonly collisionY?: number | undefined;
  readonly programmaticScrollGraceMs?: number | undefined;
  readonly onStopFollow?:
    | ((
        reason: CollaborationFollowStopReason,
        replicaId: string | null,
      ) => void)
    | undefined;
  readonly onFollowJump?:
    ((peer: CollaborationOverlayPeer) => void) | undefined;
  readonly onFrame?: ((frame: CollaborationOverlayFrame) => void) | undefined;
  readonly renderIndicators?:
    | ((indicators: readonly CollaborationOffscreenIndicator[]) => ReactNode)
    | undefined;
  readonly renderClusters?:
    | ((
        clusters: readonly CollaborationLabelCluster[],
        toggleCluster: (clusterId: string) => void,
      ) => ReactNode)
    | undefined;
}

/**
 * Connects `CollaborationOverlay` to a rendered document canvas and optional
 * scroll/input container cleanly under React 19 StrictMode and SSR.
 * Never steals focus, never modifies local selection/history, and never
 * disposes host-owned collaboration room handles.
 */
export function CollaborationOverlayHost({
  sourceRef,
  scrollContainerRef,
  peers,
  viewport,
  followingReplicaId = null,
  composing = false,
  labelMode = "dom",
  collisionX,
  collisionY,
  programmaticScrollGraceMs,
  onStopFollow,
  onFollowJump,
  onFrame,
  renderIndicators,
  renderClusters,
}: CollaborationOverlayHostProps) {
  const overlayRef = useRef<CollaborationOverlay | null>(null);
  const callbacksRef = useRef({ onStopFollow, onFollowJump, onFrame });
  callbacksRef.current = { onStopFollow, onFollowJump, onFrame };

  const [frame, setFrame] = useState<CollaborationOverlayFrame | null>(null);
  const wantFrameState = Boolean(renderIndicators || renderClusters);

  useEffect(() => {
    const source = sourceRef.current;
    if (!source) return undefined;

    const overlay = new CollaborationOverlay(source, {
      labelMode,
      collisionX,
      collisionY,
      programmaticScrollGraceMs,
      onStopFollow: (reason, replicaId) => {
        callbacksRef.current.onStopFollow?.(reason, replicaId);
      },
      onFollowJump: (peer) => {
        callbacksRef.current.onFollowJump?.(peer);
      },
      onFrame: (nextFrame) => {
        callbacksRef.current.onFrame?.(nextFrame);
        if (wantFrameState) {
          setFrame(nextFrame);
        }
      },
    });
    overlayRef.current = overlay;

    const scrollTarget = scrollContainerRef?.current;
    const detachFollow = scrollTarget
      ? overlay.attachFollowListeners(scrollTarget)
      : undefined;

    return () => {
      detachFollow?.();
      overlay.dispose();
      if (overlayRef.current === overlay) {
        overlayRef.current = null;
      }
    };
  }, [
    sourceRef,
    scrollContainerRef,
    labelMode,
    collisionX,
    collisionY,
    programmaticScrollGraceMs,
    wantFrameState,
  ]);

  useEffect(() => {
    overlayRef.current?.setComposing(composing);
  }, [composing]);

  useEffect(() => {
    const overlay = overlayRef.current;
    if (!overlay) return;
    const current = overlay.getFollowingReplicaId();
    if (followingReplicaId && current !== followingReplicaId) {
      const returnLoc: CollaborationReturnLocation = {
        pageKey: viewport.pageKey,
        scrollX: viewport.scrollX,
        scrollY: viewport.scrollY,
        zoom: viewport.zoom,
      };
      overlay.followTarget(followingReplicaId, returnLoc);
    } else if (!followingReplicaId && current !== null) {
      overlay.stopFollowing("user-cancelled");
    }
  }, [
    followingReplicaId,
    viewport.pageKey,
    viewport.scrollX,
    viewport.scrollY,
    viewport.zoom,
  ]);

  useEffect(() => {
    overlayRef.current?.render(peers, viewport);
  }, [peers, viewport]);

  if (!wantFrameState || !frame) {
    return null;
  }

  return (
    <>
      {renderIndicators ? renderIndicators(frame.indicators) : null}
      {renderClusters
        ? renderClusters(frame.clusters, (clusterId) => {
            overlayRef.current?.toggleCluster(clusterId);
          })
        : null}
    </>
  );
}
