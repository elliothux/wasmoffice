import { messages } from "@open-document/ui/messages";
import type { Locale } from "@open-document/ui/types";

const bookmarkNameHelp =
  "书签名称须以字母、汉字或下划线开头，后面可加数字，不能有空格。最多 40 位，部分生僻字占两位。";

const referenceMessages: Readonly<Record<string, string>> = {
  "Select one simple page field or its adjacent caret":
    "请选择一个简单域，或将光标放在域的边缘。",
  "Chapter references use the caption heading level":
    "章节引用使用题注的标题级别。",
  "Citations use the document sources and explicit citation update":
    "请在文献源中编辑引文，然后更新引文。",
  "Select an available bookmark for the page reference":
    "请选择可用的书签作为引用目标。",
  "Invalid page reference target": "引用目标无效，请检查书签名称与引用设置。",
  "Invalid bookmark name": bookmarkNameHelp,
  "Bookmark names require 1–40 UTF-16 units, start with a letter or underscore, and may also contain decimal digits and combining marks":
    bookmarkNameHelp,
  "Bookmark name already exists": "书签名称已存在，请换一个名称。",
  "Invalid bookmark creation": "无法在当前选区创建书签。",
  "Bookmark catalog is full": "书签数量已达上限。",
  "Bookmark catalog exceeds budget": "书签数量已达上限。",
  "Bookmark history exceeds budget": "此次书签编辑超过撤销历史容量。",
  "Bookmark identities exhausted": "已没有可用的书签编号。",
  "Bookmark is inside a protected container": "书签位于受保护的内容中。",
  "Bookmark names and paired identities must be unique and ordered":
    "书签名称重复，或起止标记未正确配对。",
  "Bookmark fields require atomic field editing support":
    "书签关联了暂不支持同步编辑的域。",
  "Bookmark links require a supported header or footer":
    "此书签链接所在的页眉或页脚暂不支持编辑。",
  "Bookmark references in other document parts require editing support":
    "文档其他部分引用了此书签，暂不支持同步编辑。",
  "Extended bookmark links require editing support":
    "此书签链接包含暂不支持编辑的扩展内容。",
  "Extended or incomplete bookmark markers require editing support":
    "书签标记包含扩展内容或不完整，暂不支持编辑。",
  "Running bookmark links require an ordinary paragraph":
    "页眉或页脚中的书签链接需要位于普通段落。",
  "This structural edit would remove or break a bookmark":
    "此操作会删除书签或破坏其范围。",
  "Unknown bookmark markup must be preserved":
    "此书签含有需要保留的标记，暂不支持编辑。",
  "Unknown or protected bookmark": "找不到该书签，或书签已受保护。",
  "Use the cover page command to change its bookmark":
    "请通过封面设置修改此书签。",
  "Encrypted DOCX is read-only": "加密文档为只读模式，无法编辑。",
  "Encrypted DOCX is read-only; editing is disabled":
    "加密文档为只读模式，已禁用编辑。",
  "Click a document position first": "请先在文档中点击光标位置。",
  "Input queue is full": "输入队列已满，请稍后再试。",
  "Paste exceeds command budget": "粘贴内容超出单次操作上限。",
  "Input exceeds command budget": "输入内容超出单次操作上限。",
  "Complete or cancel composition before this operation":
    "请先完成或取消当前输入法组合。",
  "Editor input is paused": "编辑器输入已暂停。",
  "Wait for editing to resume": "请等待编辑恢复完成。",
  "Selection unavailable while editing is stopped":
    "编辑已暂停，当前无法获取选区。",
  "Invalid zoom": "缩放比例无效。",
  "Note numbering belongs to an older document state":
    "注释编号状态已过期，请重新读取。",
  "Note numbering requires structured editing":
    "当前注释编号受保护，无法直接修改。",
  "Note catalog belongs to an older document state":
    "注释目录已过期，请重新读取。",
  "Revision catalog belongs to an older document state":
    "修订记录已过期，请重新读取。",
  "Index catalog is stale": "索引目录已过期，请重新读取。",
  "Table of contents catalog is stale": "目录状态已过期，请重新读取。",
  "Document protection state is stale": "文档保护状态已过期，请重新读取。",
};

const layoutAreasZh: Readonly<Record<string, string>> = {
  "page-background": "页面背景",
  notes: "脚注与尾注",
  header: "页眉",
  footer: "页脚",
  table: "表格",
  shape: "形状",
  chart: "图表",
  drawing: "图形",
  section: "分节",
  column: "分栏",
  "text-box": "文本框",
  list: "列表",
  math: "公式",
};

function localizeDocxZh(detail: string): string {
  if (Object.hasOwn(referenceMessages, detail))
    return referenceMessages[detail]!;
  if (detail.startsWith("Encrypted DOCX"))
    return "加密文档为只读模式，无法直接编辑。";
  if (detail.startsWith("Preview requires every glyph"))
    return "当前字体缺少部分字形，预览已使用回退处理。";
  if (detail.startsWith("unsupported-layout:")) {
    const rest = detail.slice("unsupported-layout:".length);
    const sep = rest.indexOf(":");
    const areaKey = sep >= 0 ? rest.slice(0, sep) : rest;
    const reason = sep >= 0 ? rest.slice(sep + 1).trim() : "";
    const area = layoutAreasZh[areaKey] ?? areaKey;
    return reason
      ? `暂不支持的版式（${area}）：${reason}`
      : `暂不支持的版式（${area}）。`;
  }
  return detail;
}

export function docxMessage(locale: Locale, detail: string): string {
  if (detail === "The document or selection has changed")
    return messages(locale).targetChanged;
  if (detail === "Columns require at least 12pt of text width")
    return messages(locale).columnTextWidth;
  return locale === "zh-CN" ? localizeDocxZh(detail) : detail;
}
