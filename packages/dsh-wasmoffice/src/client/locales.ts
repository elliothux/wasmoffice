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
  errorNotFoundTitle: "找不到文档",
  errorNotFoundHint:
    "文件可能已被移动、重命名或删除。请确认文件仍存在于当前工作区后重试。",
  errorForbiddenTitle: "无权访问此文档",
  errorForbiddenHint:
    "当前会话无权访问该文件，请检查登录状态或工作区路径权限。",
  errorUnsupportedTitle: "暂不支持预览此格式",
  errorUnsupportedHint: "目前仅支持 PPTX、DOCX、XLSX 和 PDF 文件预览。",
  errorDeckPendingTitle: "演示文稿预览尚未就绪",
  errorDeckPendingHint: "Agent 仍在生成幻灯片内容，请稍候片刻后点击重试。",
  errorTooLargeTitle: "文档超出大小限制",
  errorTooLargeHint: "当前文件体积超过允许上限，请精简内容后重试。",
  errorNetworkTitle: "无法加载文档",
  errorNetworkHint: "网络连接中断或本地服务暂时不可用，请检查连接后重试。",
  errorCorruptTitle: "文档无法解析",
  errorCorruptHint:
    "文件可能已损坏、受密码保护或格式异常，请确认文件可正常打开。",
  errorGenericTitle: "预览加载失败",
  errorGenericHint: "发生意外错误，可尝试重试或展开技术详情排查原因。",
  errorRetry: "重试",
  errorCopyDetails: "复制详情",
  errorCopied: "已复制",
  errorDetailsToggle: "技术详情",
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
  errorNotFoundTitle: "Document not found",
  errorNotFoundHint:
    "This file may have been moved, renamed, or deleted. Check that it still exists in the workspace and try again.",
  errorForbiddenTitle: "Access denied",
  errorForbiddenHint:
    "This session does not have permission to access the file. Check authentication or workspace permissions.",
  errorUnsupportedTitle: "Unsupported file format",
  errorUnsupportedHint:
    "Only PPTX, DOCX, XLSX, and PDF files are supported for preview.",
  errorDeckPendingTitle: "Presentation preview not ready",
  errorDeckPendingHint:
    "The agent is still generating slides. Wait a moment and retry.",
  errorTooLargeTitle: "Document too large",
  errorTooLargeHint:
    "This file exceeds the allowed size limit. Reduce its size and try again.",
  errorNetworkTitle: "Unable to load document",
  errorNetworkHint:
    "The connection was interrupted or the local service is temporarily unavailable. Check your connection and retry.",
  errorCorruptTitle: "Could not open document",
  errorCorruptHint:
    "The file may be damaged, password-protected, or malformed. Verify that it opens cleanly.",
  errorGenericTitle: "Failed to load preview",
  errorGenericHint:
    "An unexpected error occurred. Retry or expand technical details to investigate.",
  errorRetry: "Retry",
  errorCopyDetails: "Copy details",
  errorCopied: "Copied",
  errorDetailsToggle: "Technical details",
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
