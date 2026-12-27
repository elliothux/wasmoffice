export const WASMOFFICE_LOCALE_NAMESPACE = "wasmoffice";

export const zhStrings: Readonly<Record<string, string>> = Object.freeze({
  tabTitle: "Office 预览",
  statusEditing: "编辑中",
  statusDraft: "实时草稿",
  statusError: "错误",
  timelineToggle: "步骤",
  timelineEmpty: "暂无编辑记录",
  refresh: "刷新",
  emptyTitle: "等待文档任务",
  emptyHint:
    "让 Agent 创建或编辑 PPTX、DOCX、XLSX、PDF 后，将在此实时显示进度与画面。",
  loading: "正在加载文档预览…",
  agentBadge: "Agent",
  followAgent: "跟随编辑",
  followingPaused: "已暂停跟随",
  jumpToAgent: "回到编辑页",
  syncing: "正在同步画面…",
  updatedPrefix: "已更新",
  editMode: "编辑",
  previewMode: "预览",
  editDisabledLive: "Agent 正在编辑，完成后可切换编辑模式",
  editDisabledDeck: "演示文稿生成完成后可编辑",
  externalUpdateNotice: "Agent 已更新文档，点击刷新加载最新版本",
  saveFailed: "保存失败",
});

export const enStrings: Readonly<Record<string, string>> = Object.freeze({
  tabTitle: "Office Preview",
  statusEditing: "Editing",
  statusDraft: "Live Draft",
  statusError: "Error",
  timelineToggle: "Steps",
  timelineEmpty: "No edit steps yet",
  refresh: "Refresh",
  emptyTitle: "Waiting for document",
  emptyHint:
    "Ask the agent to create or edit a PPTX, DOCX, XLSX, or PDF to watch live progress here.",
  loading: "Loading document preview…",
  agentBadge: "Agent",
  followAgent: "Follow",
  followingPaused: "Paused",
  jumpToAgent: "Jump to edit",
  syncing: "Syncing…",
  updatedPrefix: "Updated",
  editMode: "Edit",
  previewMode: "Preview",
  editDisabledLive: "Wait for agent edits to finish before editing",
  editDisabledDeck: "Editing is available once deck build completes",
  externalUpdateNotice:
    "Agent updated this document — click Refresh to load latest",
  saveFailed: "Save failed",
});

export function createTranslator(
  activeLocale: () => string | undefined,
): (key: string) => string {
  return (key: string) => {
    const active = activeLocale() ?? "zh";
    const dict = active.toLowerCase().startsWith("en") ? enStrings : zhStrings;
    return dict[key] ?? enStrings[key] ?? key;
  };
}
