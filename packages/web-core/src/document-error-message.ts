const stageMessages: Readonly<Record<string, string>> = {
  "Document engine failed": "文档引擎运行失败",
  "Document worker failed": "文档处理线程运行失败",
  "Document input failed": "读取文档失败",
  "Document container failed": "读取文档包失败",
  "Document open failed": "打开文档失败",
  "Document font failed": "加载字体失败",
  "Document image failed": "处理图片失败",
  "Document layout failed": "文档布局失败",
  "Document draw failed": "绘制文档失败",
  "Document save failed": "保存文档失败",
};

const documentMessages: Readonly<Record<string, string>> = {
  "Paragraph exceeds 4096 UTF-16 units": "段落文本超过 4096 个 UTF-16 编码单元",
  "Paragraph exceeds 32767 UTF-16 units":
    "段落文本超过 32767 个 UTF-16 编码单元",
  "A file is already opening": "正在打开文件，请稍后重试",
  "A file change is in progress": "正在切换文件，请稍后重试",
  "A file change is already in progress": "正在切换文件，请稍后重试",
  "A valid file name is required": "请输入有效的文件名",
  "Another output is in progress": "正在输出其他文件，请稍后重试",
  "Page images are unavailable": "无法获取页面图像",
  "The document has no page images": "文档中没有可输出的页面图像",
  "Document input exceeds budget": "文档大小超出限制",
  "Editor is disposed": "编辑器已关闭",
  "Editor is not mounted": "编辑器尚未打开文档",
  "Retained source budget exceeded": "文档源数据超过保留大小限制",
  "Budgets must be nonnegative": "资源限制不能为负数",
  "Source size must be nonnegative": "文档大小不能为负数",
  "Package source budget exceeded": "文档包大小超过限制",
  "OLE compound files are unsupported. This container is used by legacy Office files and encrypted OOXML packages.":
    "不支持 OLE 复合文件。旧版 Office 文件和加密的 OOXML 文档包使用此容器。",
  "Missing ZIP end record": "缺少 ZIP 结束记录",
  "Multi-disk ZIP is unsupported": "不支持分卷 ZIP",
  "ZIP64 is unsupported": "不支持 ZIP64",
  "ZIP64 or size outside i32 range":
    "不支持 ZIP64，或条目大小超出 32 位整数范围",
  "Entry count budget exceeded": "ZIP 条目数量超过限制",
  "Invalid central directory range": "ZIP 中央目录范围无效",
  "Central directory budget exceeded": "ZIP 中央目录大小超过限制",
  "ZIP reader already finished": "ZIP 读取器已完成读取",
  "Invalid central record": "ZIP 中央目录记录无效",
  "Encrypted ZIP, compression or flags unsupported":
    "不支持加密的 ZIP、此压缩方法或此标志",
  "Stored entry sizes differ": "未压缩条目的大小记录不一致",
  "Central record exceeds directory": "ZIP 记录超出中央目录范围",
  "Invalid UTF-8 entry name": "ZIP 条目名称的 UTF-8 编码无效",
  "Empty or duplicate entry name": "ZIP 条目名称为空或重复",
  "Local header overlaps directory": "ZIP 本地文件头与中央目录重叠",
  "Local/central metadata mismatch": "ZIP 本地文件头与中央目录中的元数据不一致",
  "Local/central name mismatch": "ZIP 本地文件头与中央目录中的条目名称不一致",
  "Entry overlaps directory": "ZIP 条目与中央目录重叠",
  "Local ZIP64 sizes differ from the directory":
    "ZIP64 本地文件头与中央目录中的大小记录不一致",
  "Local/central sizes or CRC differ":
    "ZIP 本地文件头与中央目录中的大小或 CRC 校验值不一致",
  "Conflicting descriptor metadata": "ZIP 数据描述符的元数据不一致",
  "Truncated data descriptor": "ZIP 数据描述符不完整",
  "Invalid data descriptor": "ZIP 数据描述符无效",
  "Directory size/count mismatch": "ZIP 中央目录的大小或条目数不一致",
  "Overlapping ZIP entries": "ZIP 条目相互重叠",
  "Package is closed": "文档包已关闭",
  "Entry does not exist": "ZIP 条目不存在",
  "Entry decode budget exceeded": "归档部件解码大小超出上限",
  "Entry or cumulative decode budget exceeded":
    "归档部件或累计解码大小超出上限",
  "Entry size or CRC mismatch": "ZIP 条目大小或 CRC 校验值不匹配",
  "Truncated byte range": "读取的字节范围不完整",
  "Source returned an incomplete range": "文档源返回的字节范围不完整",
  "Truncated ZIP extra field": "ZIP 扩展字段不完整",
  "Invalid ZIP extra field length": "ZIP 扩展字段长度无效",
  "Duplicate ZIP64 extra field": "ZIP64 扩展字段重复",
};

export function documentErrorMessage(
  locale: string | undefined,
  message: string,
  localizeDetail?: (message: string) => string,
): string {
  if (locale !== "zh-CN") return message;
  if (Object.hasOwn(stageMessages, message)) return stageMessages[message]!;
  if (Object.hasOwn(documentMessages, message))
    return documentMessages[message]!;

  const wrapped = /^(Document [a-z]+ failed)(?: \((.*?)\))?: (.*)$/s.exec(
    message,
  );
  if (!wrapped || !Object.hasOwn(stageMessages, wrapped[1]!))
    return localizeDetail?.(message) ?? message;
  const [, stage, resource, detail] = wrapped;
  return (
    stageMessages[stage!] +
    (resource === undefined ? "" : `（${resource}）`) +
    "：" +
    documentErrorMessage(locale, detail!, localizeDetail)
  );
}
