export {
  COPILOT_STORAGE_KEY,
  CopilotSettingsStore,
  DEFAULT_COPILOT_SETTINGS,
  PROVIDER_PRESETS,
  maskApiKey,
  redactSecret,
  type CopilotProviderKind,
  type CopilotProviderSettings,
  type CopilotSettingsSnapshot,
  type CopilotSettingsStoreOptions,
  type CopilotToolMode,
  type ProviderId,
  type StorageLike,
} from "./settings.js";

export {
  InlineSuggestionController,
  SELECTION_ACTIONS,
  SLASH_COMMANDS,
  isImeComposingEvent,
  matchSlashCommands,
  parseSlashCommand,
  type InlineSuggestionKeyResult,
  type InlineSuggestionState,
  type KeyboardEventLike,
  type ParsedSlashCommand,
  type SelectionActionDef,
  type SelectionActionId,
  type SlashCommandDef,
  type SlashCommandId,
} from "./commands.js";

export {
  CopilotController,
  DEFAULT_TRACKING_AUTHOR,
  type CopilotCandidate,
  type CopilotCandidateDiffEntry,
  type CopilotCitation,
  type CopilotCitationJumpResult,
  type CopilotControllerOptions,
  type CopilotDeckProgress,
  type CopilotDeckStageId,
  type CopilotDeckStageStatus,
  type CopilotDeckStep,
  type CopilotDeckThumbnail,
  type CopilotMessage,
  type CopilotSendOptions,
  type CopilotState,
  type CopilotStatus,
  type CopilotToolActivity,
  type CopilotToolState,
  type CopilotTranscriptEntry,
  type StageCandidateInput,
} from "./controller.js";

export { CopilotPanel, type CopilotPanelProps } from "./CopilotPanel.js";
export {
  COPILOT_PANEL_ID,
  COPILOT_PLUGIN_ID,
  createCopilotPlugin,
  type CopilotPluginOptions,
} from "./plugin.js";
