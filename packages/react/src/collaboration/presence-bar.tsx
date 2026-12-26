import { useRef, type KeyboardEvent } from "react";
import type { CollaborationPeerInfo } from "./types.js";

const DEFAULT_MAX_VISIBLE_PEERS = 8;

export interface CollaborationPresenceBarProps {
  readonly peers: readonly CollaborationPeerInfo[];
  readonly overflowPeerCount?: number | undefined;
  readonly followingReplicaId?: string | null | undefined;
  readonly sharePresence: boolean;
  readonly canReturnToLocation?: boolean | undefined;
  readonly maxVisiblePeers?: number | undefined;
  readonly onFollow?: ((replicaId: string) => void) | undefined;
  readonly onStopFollowing?: (() => void) | undefined;
  readonly onReturnToLocation?: (() => void) | undefined;
  readonly onSharePresenceChange?: ((share: boolean) => void) | undefined;
  readonly onOverflowClick?: (() => void) | undefined;
  readonly label?: string | undefined;
  readonly className?: string | undefined;
}

function getPeerAriaLabel(
  peer: CollaborationPeerInfo,
  isFollowing: boolean,
): string {
  const parts: string[] = [peer.displayName];
  if (peer.isAgent) {
    parts.push(peer.toolCategory ? `Agent (${peer.toolCategory})` : "Agent");
  }
  if (peer.online === false) parts.push("offline");
  else if (peer.activity) parts.push(peer.activity);
  if (peer.readOnly) parts.push("read-only");
  if (isFollowing) parts.push("following");
  else if (peer.online !== false) parts.push("follow");
  return parts.join(", ");
}

/**
 * Keyboard-accessible peer presence bar showing color + name/icon (never
 * color-only), Agent `toolCategory` badges (never prompts/clipboard/IME),
 * Follow / Stop Following / Return-to-my-location controls, overflow count,
 * and Share Position toggle.
 */
export function CollaborationPresenceBar({
  peers,
  overflowPeerCount = 0,
  followingReplicaId = null,
  sharePresence,
  canReturnToLocation = false,
  maxVisiblePeers = DEFAULT_MAX_VISIBLE_PEERS,
  onFollow,
  onStopFollowing,
  onReturnToLocation,
  onSharePresenceChange,
  onOverflowClick,
  label = "Active collaborators",
  className,
}: CollaborationPresenceBarProps) {
  const peerListRef = useRef<HTMLDivElement | null>(null);
  const safeMax = Math.max(1, maxVisiblePeers);
  const visiblePeers = peers.slice(0, safeMax);
  const foldedLocalCount = Math.max(0, peers.length - visiblePeers.length);
  const totalOverflow = Math.max(0, overflowPeerCount) + foldedLocalCount;

  const handlePeerKeyDown = (event: KeyboardEvent<HTMLButtonElement>): void => {
    const container = peerListRef.current;
    if (!container) return;
    const buttons = Array.from(
      container.querySelectorAll<HTMLButtonElement>(
        "button[data-collab-peer-button]",
      ),
    );
    const index = buttons.indexOf(event.currentTarget);
    if (index < 0 || buttons.length === 0) return;

    let nextIndex: number | null = null;
    if (event.key === "ArrowRight") nextIndex = (index + 1) % buttons.length;
    else if (event.key === "ArrowLeft")
      nextIndex = (index - 1 + buttons.length) % buttons.length;
    else if (event.key === "Home") nextIndex = 0;
    else if (event.key === "End") nextIndex = buttons.length - 1;

    if (nextIndex !== null) {
      event.preventDefault();
      buttons[nextIndex]?.focus();
    }
  };

  const classes = className
    ? `wasmoffice-collab-presence-bar ${className}`
    : "wasmoffice-collab-presence-bar";

  return (
    <div role="toolbar" aria-label={label} className={classes}>
      <div
        ref={peerListRef}
        role="group"
        aria-label="Collaborators"
        className="wasmoffice-collab-peer-list"
      >
        {visiblePeers.map((peer) => {
          const isFollowing = followingReplicaId === peer.replicaId;
          const isOffline = peer.online === false;
          const glyph = peer.isAgent ? "AI" : isOffline ? "○" : "●";

          return (
            <button
              key={peer.replicaId}
              type="button"
              data-collab-peer-button=""
              data-replica-id={peer.replicaId}
              data-is-agent={peer.isAgent ? "true" : "false"}
              data-following={isFollowing ? "true" : "false"}
              disabled={isOffline || !onFollow}
              aria-pressed={isFollowing}
              aria-label={getPeerAriaLabel(peer, isFollowing)}
              className="wasmoffice-collab-peer-button"
              onKeyDown={handlePeerKeyDown}
              onClick={() => {
                if (isFollowing) onStopFollowing?.();
                else onFollow?.(peer.replicaId);
              }}
            >
              <span
                aria-hidden="true"
                className="wasmoffice-collab-peer-swatch"
                style={{ backgroundColor: peer.color }}
              >
                {glyph}
              </span>
              <span className="wasmoffice-collab-peer-name">
                {peer.displayName}
              </span>
              {peer.isAgent ? (
                <span
                  className="wasmoffice-collab-agent-badge"
                  data-collab-agent-tool={peer.toolCategory ?? ""}
                >
                  {peer.toolCategory ? `Agent · ${peer.toolCategory}` : "Agent"}
                </span>
              ) : null}
              {isOffline ? (
                <span className="wasmoffice-collab-peer-state">(offline)</span>
              ) : isFollowing ? (
                <span className="wasmoffice-collab-peer-state">
                  (following)
                </span>
              ) : peer.readOnly ? (
                <span className="wasmoffice-collab-peer-state">(view)</span>
              ) : null}
            </button>
          );
        })}

        {totalOverflow > 0 ? (
          onOverflowClick ? (
            <button
              type="button"
              className="wasmoffice-collab-overflow-badge"
              data-collab-overflow-count={totalOverflow}
              aria-label={`${totalOverflow} more peers`}
              onClick={onOverflowClick}
            >
              +{totalOverflow} peers
            </button>
          ) : (
            <span
              className="wasmoffice-collab-overflow-badge"
              data-collab-overflow-count={totalOverflow}
            >
              +{totalOverflow} peers
            </span>
          )
        ) : null}
      </div>

      {followingReplicaId !== null && onStopFollowing ? (
        <button
          type="button"
          className="wasmoffice-collab-stop-follow"
          data-collab-action="stop-following"
          onClick={onStopFollowing}
        >
          Stop following
        </button>
      ) : null}

      {(followingReplicaId !== null || canReturnToLocation) &&
      onReturnToLocation ? (
        <button
          type="button"
          className="wasmoffice-collab-return-location"
          data-collab-action="return-to-location"
          onClick={onReturnToLocation}
        >
          Return to my location
        </button>
      ) : null}

      {onSharePresenceChange ? (
        <button
          type="button"
          className="wasmoffice-collab-share-toggle"
          data-collab-action="toggle-share-position"
          aria-pressed={sharePresence}
          onClick={() => onSharePresenceChange(!sharePresence)}
        >
          {sharePresence ? "Share position: On" : "Share position: Off"}
        </button>
      ) : null}
    </div>
  );
}
