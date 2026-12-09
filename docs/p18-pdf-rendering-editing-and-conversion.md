# P18 PDF 专业字体色彩、原位重排编辑与转换深化

状态为 `planned`。已交付的阅读、对象编辑、表单、物理脱敏与转换范围见 [PDF 格式合同](references/formats/pdf.md)。

## 用户结果与范围

- 用户能阅读和搜索专业 PDF 中的竖排、混合字体、专色、复杂渐变和透明内容。
- 用户可在文件允许的范围内原位调整多行文字、添加常用批注、填写跨页字段，并选择带密码另存。
- 多栏和复杂版面可转换为可编辑 Office 内容。结果说明丢失或近似的部分，用户可据此决定是否接受转换。

## 代码归属与参考

`modules/formats/src/pdf` 持有文字映射、页面解释、色彩、对象事务、表单与加密写出，`modules/formats/src/pdf-convert` 重建 Office 语义和版式。`modules/layout` 复用字体度量和字形几何。`packages/pdf` 与领域 Worker 接通选择、编辑、权限、导出和诊断，区间读写与调度归 [P15](p15-streaming-runtime-and-recovery.md#p153-pdf-区间编辑线性化与分批续跑)。

查看 `references/onlyoffice/DocumentServer/core/PdfFile` 的字体、色彩与对象写回。`references/genoffice/apps/pdf` 的 PDFium 路径提供原位文字、批注和保存交互参考。独立参考用 PDFium 和 Poppler。[ONLYOFFICE PdfFile](https://github.com/ONLYOFFICE/core/tree/3250a848ee4ef20c2fb8c38dc86350ec579124b8/PdfFile) · [GenOffice PDF 源码](https://github.com/genspark-ai/genoffice/tree/5eab98adc8d0ebf6ecea687e42400a791ef58d64/apps/pdf/src)

## P18.1 复杂字体与编码

- 扩展缺 `ToUnicode` 的 TrueType 子集字形识别、Type0 `Identity-V` 与 CJK CMap、Type1/CFF/CFF2 复杂子程序及混合字体文本提取。
- 区分可显示的字形和可信的 Unicode 映射。对照竖排行进方向、混合字体阅读顺序、复制和搜索结果，遇到无法确定的映射保留诊断及编辑保护。

## P18.2 专业色彩、Shading 与透明合成

- 实现完整 CMYK ICC 变换及 Separation、DeviceN 专色回退。覆盖基于函数、通用径向、Coons 与 Tensor-product 网格 Shading。
- 扩展 Luminosity 软遮罩和嵌套 Form XObject 裁剪。核对颜色、透明边缘、裁剪与混合，分别比较独立栅格结果和原生输出。

## P18.3 阅读路径轻度结构容错

在明确字节和工作量上限内处理尾部多余字节、流 `/Length` 轻微偏差、坏 `xref` 和可隔离的空对象引用。记录修复与不完整对象的诊断。测试打开和页面访问、拒绝不可恢复文件、预算边界及回收。编辑写回与物理脱敏始终执行严格完整性校验。

## P18.4 原位文本、批注、表单与密码另存

- 基于原字体度量，让可隔离的源文字对象在同字体中跨行重排。验证候选行框、字形映射、原文字资源及共享对象隔离，再原子提交。
- 追加 `FreeText`、箭头和测量批注。支持 `NeedAppearances` 无外观流的带值控件与跨页共享字段。页内、重开后和独立查看器分别核对值、外观及交互。
- 为支持的安全处理器提供密码加密另存。检查密码、权限、错误密码后的拒绝、输出结构及独立重开。签名原件继续依据对象和权限保护。[PDF 签名阶段](p20-peripheral-capabilities.md)

## P18.5 复杂版面转换与上游原件验收

- PDF → DOCX 重建多栏和阅读顺序。PDF → XLSX 重建带跨行或合并语义的表格。PDF → PPTX 保留页内图文几何与可编辑对象。分别核对语义、可编辑性和重开后的版式。
- 对照复杂 CJK 表单填写、字体、图形、结构容错和转换样本，分别验证视觉、文字、源保存及脱敏副本的对象和像素边界。PDF 上游原件不少于 100 份。

### 黄金集与鲁棒性入口

从本地 `references/pdfjs/test/pdfs/`（989 份）与 `references/pdfium/testing/resources/`（301 份 PDF、508 份 `.in` 与像素预期 PNG）中按未覆盖特征族补充代表样本：

1. **字体与编码**：无 ToUnicode 的 TrueType 子集、Type0 竖排（`Identity-V` / CJK CMap）、含复杂子程序的 Type1/CFF、多字体混合文本提取。
2. **图形与色彩**：径向渐变（Function-based / Radial shading）、Luminosity 软遮罩、DeviceN / Separation 色彩空间回退、嵌套 Form XObject 裁剪。
3. **交互表单与批注**：跨页共享字段、无外观流（`NeedAppearances`）的带值文本/列表控件、常见印章与自由文本（FreeText）批注。
4. **轻度结构容错**：借鉴 PDFium 与 `qpdf` 用例，对尾部多余字节、流 `/Length` 轻微偏差、空对象引用建立受控容错策略（仅在阅读路径容错，保存/脱敏仍遵守严格完整性保护）。
5. **标准与鲁棒性语料**：[veraPDF corpus](https://github.com/veraPDF/veraPDF-corpus)（CC BY 4.0）的 PDF/A 与 ISO 32000 原子用例补只读打开与声明范围；PDFium `testing/resources` 的像素预期 PNG 补独立栅格对照；[Stressful PDF Corpus](https://pdfa.org/stressful-pdf-corpus) 只在隔离环境抽样用于预算拒绝与恢复，不入仓。PDF 上游原件不少于 100 份。

抽取 ReportLab、WPS 和其他工具的固定 PDF 导出，按生产工具核对阅读、编辑与输出。已损坏输入按恢复、降级与拒绝分别记录资格。派生输入登记原件关系，渲染预期保持独立。[语料管理](references/corpus.md)
