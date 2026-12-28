import type { InspectFormat, OfficeFormat } from "@wasmoffice/wasm";
import type {
  ExternalImportDiagnostic,
  ExternalImportLossItem,
  ImporterFamily,
} from "@wasmoffice/wasm/importers";
import type { Locale } from "./types.js";

export interface ExternalImportNotice {
  readonly sourceFormat: InspectFormat;
  readonly sourceName: string;
  readonly importerFamily: ImporterFamily;
  readonly targetFormat: OfficeFormat;
  readonly displayName: string;
  readonly imported: boolean;
  readonly template: boolean;
  readonly previewOnly: boolean;
  readonly previewAvailable: boolean;
  readonly diagnostics: readonly ExternalImportDiagnostic[];
  readonly lossReport: readonly ExternalImportLossItem[];
}

export interface ExternalImportDifferenceItem {
  readonly kind: "loss" | "diagnostic";
  readonly severity: "info" | "warning" | "error";
  readonly source?: string | undefined;
  readonly label?: string | undefined;
  readonly message: string;
}

export interface DeriveExternalImportNoticeOptions {
  readonly locale?: Locale | undefined;
  readonly hasCreateEditableCopy?: boolean | undefined;
  readonly actionLabel?: string | undefined;
  readonly pendingLabel?: string | undefined;
}

export interface DerivedExternalImportNotice {
  readonly sourceFormatLabel: string;
  readonly sourceExtensionLabel: string;
  readonly targetFormatLabel: string;
  readonly targetExtensionLabel: string;
  readonly isReadOnly: true;
  readonly isConvertible: boolean;
  readonly canCreateEditableCopy: boolean;
  readonly title: string;
  readonly captionStatusLabel: string;
  readonly description: string;
  readonly dialogHint: string;
  readonly saveNote: string;
  readonly actionLabel: string;
  readonly dialogActionLabel: string;
  readonly pendingLabel: string;
  readonly dialogTitle: string;
  readonly closeLabel: string;
  readonly sourceFieldLabel: string;
  readonly targetFieldLabel: string;
  readonly saveFieldLabel: string;
  readonly previewOnlyValueLabel: string;
  readonly differencesHeading: string;
  readonly differencesSummary: string | null;
  readonly differences: readonly ExternalImportDifferenceItem[];
}

interface FormatLabelEntry {
  readonly en: string;
  readonly zh: string;
  readonly ext: string;
}

interface TargetLabelEntry {
  readonly en: string;
  readonly zh: string;
  readonly ext: string;
  readonly actionEn: string;
  readonly actionZh: string;
  readonly dialogActionEn: string;
  readonly dialogActionZh: string;
  readonly pendingEn: string;
  readonly pendingZh: string;
}

const SOURCE_FORMAT_LABELS: Readonly<Record<InspectFormat, FormatLabelEntry>> =
  {
    docx: { en: "Word", zh: "Word", ext: ".docx" },
    xlsx: { en: "Excel", zh: "Excel", ext: ".xlsx" },
    pptx: { en: "PowerPoint", zh: "PowerPoint", ext: ".pptx" },
    pdf: { en: "PDF", zh: "PDF", ext: ".pdf" },
    markdown: { en: "Markdown", zh: "Markdown", ext: ".md" },
    html: { en: "HTML", zh: "HTML", ext: ".html" },
    odt: { en: "OpenDocument Text", zh: "OpenDocument 文本文档", ext: ".odt" },
    ott: {
      en: "OpenDocument Text Template",
      zh: "OpenDocument 文本模板",
      ext: ".ott",
    },
    ods: {
      en: "OpenDocument Spreadsheet",
      zh: "OpenDocument 电子表格",
      ext: ".ods",
    },
    ots: {
      en: "OpenDocument Spreadsheet Template",
      zh: "OpenDocument 表格模板",
      ext: ".ots",
    },
    odp: {
      en: "OpenDocument Presentation",
      zh: "OpenDocument 演示文稿",
      ext: ".odp",
    },
    otp: {
      en: "OpenDocument Presentation Template",
      zh: "OpenDocument 演示模板",
      ext: ".otp",
    },
    hwpx: { en: "Hangul Document", zh: "Hangul 文档", ext: ".hwpx" },
    vsdx: { en: "Visio Drawing", zh: "Visio 绘图", ext: ".vsdx" },
    epub: { en: "EPUB", zh: "EPUB 电子书", ext: ".epub" },
    mhtml: { en: "MHTML Archive", zh: "MHTML 网页归档", ext: ".mht" },
    eml: { en: "Email Message", zh: "电子邮件", ext: ".eml" },
    doc: { en: "Legacy Word", zh: "旧版 Word", ext: ".doc" },
    xls: { en: "Legacy Excel", zh: "旧版 Excel", ext: ".xls" },
    xlsb: {
      en: "Excel Binary Workbook",
      zh: "Excel 二进制工作簿",
      ext: ".xlsb",
    },
    ppt: { en: "Legacy PowerPoint", zh: "旧版 PowerPoint", ext: ".ppt" },
    rtf: { en: "Rich Text Format", zh: "富文本格式", ext: ".rtf" },
    word2003xml: { en: "Word 2003 XML", zh: "Word 2003 XML", ext: ".xml" },
    excel2003xml: { en: "Excel 2003 XML", zh: "Excel 2003 XML", ext: ".xml" },
    hwp: { en: "Hangul Document", zh: "Hangul 文档", ext: ".hwp" },
    msg: { en: "Outlook Message", zh: "Outlook 邮件", ext: ".msg" },
    pages: { en: "Apple Pages", zh: "Apple Pages", ext: ".pages" },
    numbers: { en: "Apple Numbers", zh: "Apple Numbers", ext: ".numbers" },
    keynote: { en: "Apple Keynote", zh: "Apple Keynote", ext: ".key" },
    unknown: { en: "Unknown format", zh: "未知格式", ext: "" },
  };

const TARGET_FORMAT_LABELS: Readonly<Record<OfficeFormat, TargetLabelEntry>> = {
  docx: {
    en: "Word",
    zh: "Word",
    ext: ".docx",
    actionEn: "Create Word copy",
    actionZh: "创建 Word 副本",
    dialogActionEn: "Create Word copy and edit",
    dialogActionZh: "创建 Word 副本并编辑",
    pendingEn: "Creating…",
    pendingZh: "创建中…",
  },
  xlsx: {
    en: "Excel",
    zh: "Excel",
    ext: ".xlsx",
    actionEn: "Create Excel copy",
    actionZh: "创建 Excel 副本",
    dialogActionEn: "Create Excel copy and edit",
    dialogActionZh: "创建 Excel 副本并编辑",
    pendingEn: "Creating…",
    pendingZh: "创建中…",
  },
  pptx: {
    en: "PowerPoint",
    zh: "PowerPoint",
    ext: ".pptx",
    actionEn: "Create PowerPoint copy",
    actionZh: "创建 PowerPoint 副本",
    dialogActionEn: "Create PowerPoint copy and edit",
    dialogActionZh: "创建 PowerPoint 副本并编辑",
    pendingEn: "Creating…",
    pendingZh: "创建中…",
  },
  pdf: {
    en: "PDF",
    zh: "PDF",
    ext: ".pdf",
    actionEn: "Create PDF copy",
    actionZh: "创建 PDF 副本",
    dialogActionEn: "Create PDF copy and edit",
    dialogActionZh: "创建 PDF 副本并编辑",
    pendingEn: "Creating…",
    pendingZh: "创建中…",
  },
};

const PART_LABEL_PATTERNS: readonly {
  readonly pattern: RegExp;
  readonly en: string;
  readonly zh: string;
}[] = [
  { pattern: /(?:^|\/)document\.xml$/i, en: "Document", zh: "正文" },
  { pattern: /(?:^|\/)styles\.xml$/i, en: "Styles", zh: "样式" },
  { pattern: /(?:^|\/)numbering\.xml$/i, en: "Numbering", zh: "编号" },
  { pattern: /(?:^|\/)settings\.xml$/i, en: "Settings", zh: "设置" },
  { pattern: /(?:^|\/)footnotes\.xml$/i, en: "Footnotes", zh: "脚注" },
  { pattern: /(?:^|\/)endnotes\.xml$/i, en: "Endnotes", zh: "尾注" },
  { pattern: /(?:^|\/)comments\.xml$/i, en: "Comments", zh: "批注" },
  { pattern: /(?:^|\/)header\d*\.xml$/i, en: "Header", zh: "页眉" },
  { pattern: /(?:^|\/)footer\d*\.xml$/i, en: "Footer", zh: "页脚" },
  { pattern: /(?:^|\/)workbook\.xml$/i, en: "Workbook", zh: "工作簿" },
  {
    pattern: /(?:^|\/)worksheets\/[^/]+\.xml$/i,
    en: "Worksheet",
    zh: "工作表",
  },
  {
    pattern: /(?:^|\/)presentation\.xml$/i,
    en: "Presentation",
    zh: "演示文稿",
  },
  { pattern: /(?:^|\/)slides\/[^/]+\.xml$/i, en: "Slide", zh: "幻灯片" },
  {
    pattern: /(?:^|\/)slidemasters\/[^/]+\.xml$/i,
    en: "Slide master",
    zh: "母版",
  },
  { pattern: /(?:^|\/)theme\/[^/]+\.xml$/i, en: "Theme", zh: "主题" },
];

function humanizeDifferenceLabel(
  rawSource: string | undefined,
  isZh: boolean,
): string | undefined {
  const source = rawSource?.trim();
  if (!source) return undefined;
  for (const entry of PART_LABEL_PATTERNS) {
    if (entry.pattern.test(source)) {
      return isZh ? entry.zh : entry.en;
    }
  }
  if (source.includes("/") || /\.xml$/i.test(source)) {
    const base = source.split("/").filter(Boolean).at(-1) ?? source;
    const withoutExt = base.replace(/\.xml$/i, "");
    const words = withoutExt.replace(/[-_]+/g, " ").trim();
    if (!words) return source;
    return words.charAt(0).toUpperCase() + words.slice(1);
  }
  if (/^[a-z0-9]+(?:[-_][a-z0-9]+)+$/i.test(source)) {
    const words = source.replace(/[-_]+/g, " ");
    return words.charAt(0).toUpperCase() + words.slice(1);
  }
  return source;
}

function normalizeSeverity(raw: string): "info" | "warning" | "error" {
  const lower = raw.toLowerCase();
  if (lower === "error" || lower === "fatal" || lower === "high") {
    return "error";
  }
  if (lower === "warning" || lower === "warn" || lower === "medium") {
    return "warning";
  }
  return "info";
}

function buildDifferences(
  notice: ExternalImportNotice,
  isZh: boolean,
): readonly ExternalImportDifferenceItem[] {
  const items: ExternalImportDifferenceItem[] = [];
  for (const loss of notice.lossReport) {
    const source = loss.sourceObject || loss.targetPart || undefined;
    const label = humanizeDifferenceLabel(source, isZh);
    items.push({
      kind: "loss",
      severity: normalizeSeverity(loss.severity),
      ...(source !== undefined ? { source } : {}),
      ...(label !== undefined ? { label } : {}),
      message: loss.reason,
    });
  }
  for (const diagnostic of notice.diagnostics) {
    const source = diagnostic.part || diagnostic.code || undefined;
    const label = humanizeDifferenceLabel(source, isZh);
    items.push({
      kind: "diagnostic",
      severity: normalizeSeverity(diagnostic.severity),
      ...(source !== undefined ? { source } : {}),
      ...(label !== undefined ? { label } : {}),
      message: diagnostic.message,
    });
  }
  return items;
}

export function deriveExternalImportNoticeModel(
  notice: ExternalImportNotice,
  options?: DeriveExternalImportNoticeOptions,
): DerivedExternalImportNotice {
  const isZh = options?.locale === "zh-CN";
  const sourceEntry = SOURCE_FORMAT_LABELS[notice.sourceFormat];
  const targetEntry = TARGET_FORMAT_LABELS[notice.targetFormat];

  const sourceFormatLabel = isZh ? sourceEntry.zh : sourceEntry.en;
  const sourceExtensionLabel = sourceEntry.ext;
  const targetFormatLabel = isZh ? targetEntry.zh : targetEntry.en;
  const targetExtensionLabel = targetEntry.ext;
  const sourceDisplayExt = sourceExtensionLabel || sourceFormatLabel;

  const isConvertible = !notice.previewOnly && notice.imported;
  const canCreateEditableCopy =
    isConvertible && Boolean(options?.hasCreateEditableCopy);

  const title = isConvertible
    ? isZh
      ? `只读预览 · 编辑将创建 ${targetFormatLabel} (${targetExtensionLabel}) 副本`
      : `Imported copy: ${notice.displayName} (original read-only)`
    : isZh
      ? `只读预览（${notice.sourceName}）`
      : `Read-only preview (${notice.sourceName})`;

  const hasCreateEditableCopy = Boolean(options?.hasCreateEditableCopy);
  const captionStatusLabel = isZh
    ? notice.previewOnly || hasCreateEditableCopy
      ? "只读预览"
      : "已导入副本"
    : hasCreateEditableCopy
      ? "Read-only preview"
      : title;

  const dialogHint = isConvertible
    ? isZh
      ? `编辑将创建 ${targetFormatLabel} 副本，原文件不变`
      : `Editing creates a ${targetFormatLabel} copy without changing the original.`
    : isZh
      ? "当前格式仅支持只读预览"
      : "This format is preview-only.";

  const description = isConvertible
    ? isZh
      ? `${notice.sourceName}（${sourceFormatLabel}）为只读预览。编辑时会创建独立的 ${targetFormatLabel}（${targetExtensionLabel}）文件 ${notice.displayName}。`
      : `${notice.sourceName} (${sourceFormatLabel}) is shown as a read-only preview. Editing creates a separate ${targetFormatLabel} (${targetExtensionLabel}) file named ${notice.displayName}.`
    : isZh
      ? `${notice.sourceName}（${sourceFormatLabel}）仅支持只读预览，无法从此文件创建可编辑副本。`
      : `${notice.sourceName} (${sourceFormatLabel}) is available as a read-only preview only. No editable copy can be created from this file.`;

  const saveNote = isConvertible
    ? isZh
      ? `保存将写入 ${notice.displayName}，原始 ${sourceDisplayExt} 文件保持不变。`
      : `Saves go to ${notice.displayName}. The original ${sourceDisplayExt} file stays unchanged.`
    : isZh
      ? `原始 ${sourceDisplayExt} 文件不可编辑或覆盖。`
      : `The original ${sourceDisplayExt} file remains untouched and read-only.`;

  const customActionLabel = options?.actionLabel?.trim();
  const actionLabel =
    customActionLabel || (isZh ? targetEntry.actionZh : targetEntry.actionEn);
  const dialogActionLabel =
    customActionLabel ||
    (isZh ? targetEntry.dialogActionZh : targetEntry.dialogActionEn);

  const customPendingLabel = options?.pendingLabel?.trim();
  const pendingLabel =
    customPendingLabel ||
    (isZh ? targetEntry.pendingZh : targetEntry.pendingEn);

  const dialogTitle = isConvertible
    ? isZh
      ? "格式转换"
      : "Format conversion"
    : isZh
      ? "只读预览"
      : "Read-only preview";
  const closeLabel = isZh ? "关闭" : "Close";
  const sourceFieldLabel = isZh ? "原文件" : "Original file";
  const targetFieldLabel = isZh ? "可编辑副本" : "Editable copy";
  const saveFieldLabel = isZh ? "保存方式" : "Saving";
  const previewOnlyValueLabel = isZh
    ? "仅支持只读预览"
    : "Read-only preview only";
  const differencesHeading = isZh ? "转换差异" : "Conversion differences";

  const differences = buildDifferences(notice, isZh);
  const differencesSummary =
    differences.length === 0
      ? null
      : isZh
        ? `${differences.length} 项转换差异`
        : differences.length === 1
          ? "1 conversion difference"
          : `${differences.length} conversion differences`;

  return {
    sourceFormatLabel,
    sourceExtensionLabel,
    targetFormatLabel,
    targetExtensionLabel,
    isReadOnly: true,
    isConvertible,
    canCreateEditableCopy,
    title,
    captionStatusLabel,
    description,
    dialogHint,
    saveNote,
    actionLabel,
    dialogActionLabel,
    pendingLabel,
    dialogTitle,
    closeLabel,
    sourceFieldLabel,
    targetFieldLabel,
    saveFieldLabel,
    previewOnlyValueLabel,
    differencesHeading,
    differencesSummary,
    differences,
  };
}
