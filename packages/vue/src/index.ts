import {
  OfficeEditor as ReactOfficeEditor,
  OfficeViewer as ReactOfficeViewer,
  createCollaborationBinding,
  mountOfficeEditor,
  mountOfficeViewer,
  type CollaborationAbortSignal,
  type CollaborationBindingOptions,
  type CollaborationCommitSummary,
  type CollaborationEditorBinding,
  type CollaborationMountRoom,
  type CollaborationRoomSnapshot,
  type EditorDocument,
  type EditorMode,
  type EditorResources,
  type ExternalImportNotice,
  type Locale,
  type MarkupImportOptions,
  type MountedOfficeEditor,
  type MountedOfficeViewer,
  type MountedSnapshot,
  type OfficeDocument,
  type OfficeEditorOptions,
  type OfficeEditorProps as ReactOfficeEditorProps,
  type OfficeViewerOptions,
  type OfficeViewerProps as ReactOfficeViewerProps,
  type PluginErrorHandler,
  type ReactEditorPlugin,
  type RevealHostPolicy,
  type SavedDocument,
  type Theme,
} from "@wasmoffice/react";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import { createVueEditorComponent } from "./editor-bridge.js";

export type OfficeEditorProps = Omit<
  ReactOfficeEditorProps,
  "ref" | "slots"
> & {
  readonly slots?: FrameworkEditorSlots | undefined;
};
export type OfficeViewerProps = Omit<
  ReactOfficeViewerProps,
  "ref" | "slots"
> & {
  readonly slots?: FrameworkEditorSlots | undefined;
};

export const OfficeEditor = createVueEditorComponent<
  OfficeEditorProps,
  ReactOfficeEditorProps,
  MountedOfficeEditor
>("WasmOfficeEditor", ReactOfficeEditor);

export const OfficeViewer = createVueEditorComponent<
  OfficeViewerProps,
  ReactOfficeViewerProps,
  MountedOfficeViewer
>("WasmOfficeViewer", ReactOfficeViewer);

export { createCollaborationBinding, mountOfficeEditor, mountOfficeViewer };
export {
  CollaborationConflictPanel,
  CollaborationOverlayHost,
  CollaborationPresenceBar,
  CollaborationStatusBar,
  DISCONNECTED_COLLABORATION_SNAPSHOT,
  compareCollabSeq,
  deriveCollaborationStatus,
  formatCollabSeq,
  useCollaboration,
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
  type CollaborationOverlayHostProps,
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
} from "./collaboration/index.js";
export type {
  CollaborationAbortSignal,
  CollaborationBindingOptions,
  CollaborationCommitSummary,
  CollaborationEditorBinding,
  CollaborationMountRoom,
  CollaborationRoomSnapshot,
  EditorDocument,
  EditorMode,
  EditorResources,
  ExternalImportNotice,
  Locale,
  MarkupImportOptions,
  MountedOfficeEditor,
  MountedOfficeViewer,
  MountedSnapshot,
  OfficeDocument,
  OfficeEditorOptions,
  OfficeViewerOptions,
  PluginErrorHandler,
  ReactEditorPlugin,
  RevealHostPolicy,
  SavedDocument,
  Theme,
};
