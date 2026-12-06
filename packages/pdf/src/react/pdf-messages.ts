import type { Locale } from "@open-document/ui/types";

const reasons: Readonly<Record<string, string>> = {
  "Page order is protected by StructTreeRoot":
    "此 PDF 包含文档结构标签，无法更改页序。",
  "Page order is protected by Threads": "此 PDF 包含文章线程，无法更改页序。",
  "Unsupported numeric PDF destination protects page order":
    "此 PDF 按页码指定跳转目标，无法更改页序。",
  "Page label tree exceeds budget": "页码标签结构超出处理上限。",
  "Cyclic page label tree": "页码标签中存在循环引用。",
  "Ambiguous page label number tree": "无法确定页码标签的层级关系。",
  "Malformed page label ranges": "页码标签的编号范围格式有误。",
  "Invalid page label range": "页码标签的编号范围无效。",
  "Unknown page label properties": "页码标签包含无法识别的属性。",
  "Unsupported page label numbering": "暂不支持此页码标签的编号方式。",
  "Invalid page label start": "页码标签的起始编号无效。",
  "Page labels require an initial range":
    "页码标签缺少从第一页开始的编号范围。",
  "Page label sequence overflows": "页码标签的编号超出支持范围。",
  "Range-backed PDF is read-only": "此 PDF 按需分段读取，仅可查看。",
  "PDF operation failed: moonbitlang/pdflite/core.PdfError.StartXRefExpected":
    "找不到 PDF 交叉引用表的起始位置",
  "Finish PDF field composition before saving":
    "请先完成当前字段的输入，再保存。",
  "Finish PDF field composition before canceling":
    "请先完成当前字段的输入，再取消编辑。",
  "PDF field changes cannot be applied": "无法应用字段修改。",
  "Finish or cancel text composition before this operation":
    "请先完成或取消当前输入。",
  "Apply or cancel the PDF property draft before this operation":
    "请先应用或取消当前属性修改。",
  "Wait for the accepted PDF property edit": "请等待当前属性修改完成。",
  "This editor is in view mode": "当前为只读视图。",
  "XFA forms are protected": "XFA 表单受保护，仅可查看。",
  "Calculated forms are protected": "含自动计算的表单受保护，仅可查看。",
  "NeedAppearances requires unsupported global appearance repair":
    "此表单需要重新生成所有字段的外观，暂时仅可查看。",
  "Widget is not attached to a supported page":
    "字段控件没有关联到可编辑的页面。",
  "Locked PDF widget": "此字段控件已锁定。",
  "Malformed PDF widget flags": "字段控件的标记无效。",
  "Field has no supported widget": "此字段没有可编辑的控件。",
  "Read-only PDF field": "此 PDF 字段为只读。",
  "Unsupported PDF field type or flags": "暂不支持编辑此类型或设置的字段。",
  "Checkbox requires Off and one actual export state":
    "复选框缺少有效的选中或未选中状态。",
  "Checkbox widgets have different export states":
    "同一字段的复选框使用了不同的导出值。",
  "Checkbox normal appearances are unsupported": "暂不支持此复选框的外观。",
  "Checkbox has no state appearances": "复选框缺少选中状态的外观。",
  "Choice value is not in its option list": "当前值不在选项列表中。",
  "Widget color is unsupported": "暂不支持此字段控件的颜色。",
  "Widget appearance property is unsupported": "暂不支持此字段控件的外观设置。",
  "Widget border style is unsupported": "暂不支持此字段控件的边框样式。",
  "Rounded widget border is unsupported": "暂不支持此字段控件的圆角边框。",
  "Dashed text widget border is unsupported": "暂不支持此文本字段的虚线边框。",
  "Text field requires a default appearance": "文本字段缺少默认外观。",
  "Text field default appearance is unsupported":
    "暂不支持此文本字段的默认外观。",
  "Text field requires a bounded font size": "文本字段需要有效的字号。",
  "Unsupported text field alignment": "暂不支持此文本字段的对齐方式。",
  "Text field requires an explicit embeddable font":
    "请为文本字段指定可嵌入的字体。",
  "Text does not fit PDF field appearance": "文字超出字段的可显示范围。",
  "Unsupported list field value": "暂不支持此列表字段的值。",
  "List values do not match the field options": "列表值与可选项不匹配。",
  "Text field exceeds MaxLen or single-line constraints":
    "文本超出字段长度限制，或单行字段中包含换行。",
  "Page deletion is protected by widgets or unsupported annotation relationships":
    "此页面包含表单控件或受保护的批注关联，无法删除。",
  "A retained PDF object refers to a deleted page or annotation":
    "文档中仍有其他对象引用了要删除的页面或批注，无法删除。",
  "Retained replies or content refer to the annotation; delete the whole thread explicitly":
    "此批注仍被回复或其他内容引用，请使用“删除整条回复线程”。",
  "Encrypted PDF is read-only": "此加密 PDF 受权限保护，仅可查看。",
  "Encrypted PDF is unsupported": "暂不支持此 PDF 的加密方式。",
  "Encrypted PDF requires the full-file reader":
    "加密 PDF 需要完整读取文件，无法分段打开。",
  "PDF password is required or incorrect":
    "需要输入密码，或输入的 PDF 密码不正确。",
  "PDF password exceeds budget": "PDF 密码长度超出允许范围。",
  "PDF password must use PDFDocEncoding": "PDF 密码包含不支持的字符编码。",
  "Signed PDF: signatures have not been verified; editing is protected":
    "此 PDF 包含数字签名（尚未校验签名），已保护为只读。",
  "Certified PDF is protected; signatures have not been verified":
    "此 PDF 已启用认证保护（尚未校验签名），禁止编辑。",
  "Recovered PDF cross-reference offset; editing is protected":
    "已从损坏的交叉引用表恢复打开，文档已保护为只读。",
  "Page presentation stopped. Refresh the page or undo; committed changes remain available for saving.":
    "页面渲染已暂停。请刷新页面或撤销操作，已提交的修改仍可保存。",
  "Viewer search results exceed 10000; use a narrower query":
    "搜索结果超过 10000 条，请缩小关键词范围。",
  "PDF pages cannot move further": "所选页面已到达边界，无法继续移动。",
  "PDF page cannot move further": "当前页面已到达边界，无法继续移动。",
  "PDF import exceeds budget": "要导入的 PDF 文件大小超出预算限制。",
  "PDF page is not displayed": "当前 PDF 页面尚未显示。",
  "PDF navigation is unavailable": "无法加载 PDF 导航与目录信息。",
  "Annotation has no supported normal appearance":
    "此批注缺少可编辑的常规外观。",
  "Malformed field appearance protects design editing":
    "字段外观异常，已禁止修改字段设计。",
  "Redaction geometry cannot be bounded safely":
    "无法安全计算脱敏区域的几何边界。",
  "Widget icons or captions require explicit appearance editing":
    "字段控件包含图标或标题，需要显式外观编辑。",
  "Widget border width exceeds design limits": "字段控件边框宽度超出设计限制。",
  "Tagged annotation structure is protected":
    "带结构标签的批注受保护，无法修改。",
  "Direct annotation thread relationships are protected":
    "直接批注线程关联受保护，无法修改。",
  "Locked PDF popup": "此批注弹出窗口已锁定。",
};

export function pdfReason(locale: Locale, message: string): string {
  if (locale !== "zh-CN") return message;
  const exact = reasons[message];
  if (exact) return exact;
  for (const [prefix, translation] of [
    ["Widget relationship is protected: ", "字段控件关系受保护："],
    ["Field action or rich text is protected: ", "字段动作或富文本受保护："],
    ["Popup relationship is protected: ", "批注弹窗关系受保护："],
    ["Page deletion is protected by ", "页面删除受保护："],
    ["Page order is protected by ", "页序调整受保护："],
  ] as const) {
    if (message.startsWith(prefix))
      return translation + message.slice(prefix.length);
  }
  return message;
}
