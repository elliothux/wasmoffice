import type { Component, Snippet } from "svelte";
import {
  createCollaborationBinding,
  deriveExternalImportNoticeModel,
  mountOfficeEditor,
  mountOfficeViewer,
  type CollaborationAbortSignal,
  type CollaborationBindingOptions,
  type CollaborationCommitSummary,
  type CollaborationEditorBinding,
  type CollaborationMountRoom,
  type CollaborationRoomSnapshot,
  type CreateEditableCopyHandler,
  type DeriveExternalImportNoticeOptions,
  type DerivedExternalImportNotice,
  type EditorDocument,
  type EditorMode,
  type EditorResources,
  type ExternalImportDifferenceItem,
  type ExternalImportNotice,
  type ExternalImportNoticeDialogProps,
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
import type { EditorSlotContext } from "@wasmoffice/ui/types";
import type { FrameworkEditorSlots } from "@wasmoffice/react/bridge";
import RawExternalImportNoticeDialog from "./ExternalImportNoticeDialog.svelte";
import RawOfficeEditor from "./OfficeEditor.svelte";
import RawOfficeViewer from "./OfficeViewer.svelte";

export type OfficeEditorProps = Omit<
  ReactOfficeEditorProps,
  "ref" | "slots"
> & {
  readonly editor?: MountedOfficeEditor | null | undefined;
  readonly class?: string | undefined;
  readonly style?: string | undefined;
  readonly slots?: FrameworkEditorSlots | undefined;
  readonly toolbar?: Snippet<[EditorSlotContext]> | undefined;
  readonly navigation?: Snippet<[EditorSlotContext]> | undefined;
  readonly properties?: Snippet<[EditorSlotContext]> | undefined;
  readonly status?: Snippet<[EditorSlotContext]> | undefined;
  readonly actions?: Snippet<[EditorSlotContext]> | undefined;
};

export type OfficeViewerProps = Omit<
  ReactOfficeViewerProps,
  "ref" | "slots"
> & {
  readonly viewer?: MountedOfficeViewer | null | undefined;
  readonly class?: string | undefined;
  readonly style?: string | undefined;
  readonly slots?: FrameworkEditorSlots | undefined;
  readonly toolbar?: Snippet<[EditorSlotContext]> | undefined;
  readonly navigation?: Snippet<[EditorSlotContext]> | undefined;
  readonly properties?: Snippet<[EditorSlotContext]> | undefined;
  readonly status?: Snippet<[EditorSlotContext]> | undefined;
  readonly actions?: Snippet<[EditorSlotContext]> | undefined;
};

export const OfficeEditor: Component<
  OfficeEditorProps,
  Record<string, never>,
  "editor"
> = RawOfficeEditor;

export const OfficeViewer: Component<
  OfficeViewerProps,
  Record<string, never>,
  "viewer"
> = RawOfficeViewer;

export const ExternalImportNoticeDialog: Component<ExternalImportNoticeDialogProps> =
  RawExternalImportNoticeDialog;

export {
  createCollaborationBinding,
  deriveExternalImportNoticeModel,
  mountOfficeEditor,
  mountOfficeViewer,
};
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
  type CollaborationSnapshotStore,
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
  CreateEditableCopyHandler,
  DeriveExternalImportNoticeOptions,
  DerivedExternalImportNotice,
  EditorDocument,
  EditorMode,
  EditorResources,
  ExternalImportDifferenceItem,
  ExternalImportNotice,
  ExternalImportNoticeDialogProps,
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
