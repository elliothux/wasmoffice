import { useEffect, useRef } from "react";
import { WASMOFFICE_TAB_KIND } from "../live-protocol.js";
import {
  buildSessionFileAddress,
  type DshClientContext,
  type SidebarRightService,
} from "./dsh-client-types.js";
import { useWasmOfficeLive } from "./live-store.js";

export interface WasmOfficeHeaderTriggerProps {
  readonly sid?: string | undefined;
  readonly sessionId?: string | undefined;
  readonly ctx: DshClientContext;
}

function openOfficeTab(
  ctx: DshClientContext,
  sessionId: string,
  relativePath: string | undefined,
): void {
  const sidebarRight = ctx.get?.("sidebarRight") as
    SidebarRightService | undefined;
  if (!sidebarRight) return;
  const mountedSession =
    typeof sidebarRight.mounted?.getSnapshot === "function"
      ? sidebarRight.mounted.getSnapshot()
      : sessionId;
  if (mountedSession !== sessionId) return;
  if (relativePath && typeof sidebarRight.openResource === "function") {
    sidebarRight.openResource(
      buildSessionFileAddress(sessionId, relativePath),
      { kind: WASMOFFICE_TAB_KIND },
    );
    return;
  }
  sidebarRight.openTab?.(WASMOFFICE_TAB_KIND);
}

/**
 * Headless session observer that auto-opens the standardized WasmOffice
 * right-sidebar tab when the active session mutates a document.
 */
export function WasmOfficeHeaderTrigger(
  props: WasmOfficeHeaderTriggerProps,
): null {
  const sessionId = props.sid ?? props.sessionId;
  const { snapshot } = useWasmOfficeLive(sessionId);
  const seenOpenRevRef = useRef<number | null>(null);

  useEffect(() => {
    if (!sessionId || !snapshot) return;
    if (seenOpenRevRef.current === null) {
      seenOpenRevRef.current = snapshot.openRev;
      if (snapshot.status === "editing") {
        const activeDoc = snapshot.documents.find(
          (doc) => doc.key === snapshot.activeDocumentKey,
        );
        const filePath =
          activeDoc?.kind === "file" && activeDoc.deckId === undefined
            ? activeDoc.relativePath
            : undefined;
        openOfficeTab(props.ctx, sessionId, filePath);
      }
      return;
    }
    if (snapshot.openRev > seenOpenRevRef.current) {
      seenOpenRevRef.current = snapshot.openRev;
      const activeDoc = snapshot.documents.find(
        (doc) => doc.key === snapshot.activeDocumentKey,
      );
      const filePath =
        activeDoc?.kind === "file" && activeDoc.deckId === undefined
          ? activeDoc.relativePath
          : undefined;
      openOfficeTab(props.ctx, sessionId, filePath);
    }
  }, [props.ctx, sessionId, snapshot]);

  return null;
}
