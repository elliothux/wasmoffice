# P35 文档比较与差异定位

对照两份 DOCX 并跳转到具体差异。

状态为 `planned`。功能优先级 P2。依赖 [P17](implemented/p17-docx-layout-cjk-and-controls.md)、[P21](implemented/p21-typed-command-protocol.md)、[P28](implemented/p28-structured-extraction.md)、[P34](p34-atomic-batches-and-plugins.md)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

首批对照两份 DOCX，展示正文段落、文字、格式与表格差异。后批为 [P36](p36-reviewable-ai-edits.md) 提供 XLSX 单元格与 PPTX 对象差异。比较默认只读，保留两侧的编辑历史。现有修订接受与拒绝仍走格式命令。

读取 [DOCX 正文树](../modules/formats/src/docx/main-story-tree.mbt)、[修订投影](../modules/formats/src/docx/revision-layout.mbt)和 [ONLYOFFICE 比较入口](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/Comparison.js#L2622-L2695)。固定两侧的修订显示方式与字体配置，避免把分页变化当成正文修改。

### 实现归属

比较算法归 `modules/formats` 的对应格式，两侧各自持有 P28 版本化位置，定位复用 `modules/layout`。先从 [DOCX 选择](../packages/docx/src/web/document-selection.ts) 与[审阅入口](../packages/docx/src/web/document-review.ts)接入只读导航。Web 保留两侧会话的取消与释放句柄。

## 实施批次

1. **P35.1 对齐**。核心固定两侧文档身份和修订。按故事区、块、表格行列逐层建立候选匹配。先匹配唯一相同块，再对有界间隔做最长公共子序列。相同摘要须复核内容。重复段落使用稳定顺序。超预算时只报告可证明的块级差异及未细分范围。
2. **P35.2 细化**。按字素边界比较文字，用 UTF-16 区间返回位置。内容与有效格式分别比较，忽略纯 run 拆分。表格区分增删行、合并变化和单元格编辑。输出差异编号、类型、两侧锚点、摘要、定位状态。缺失一侧使用相邻插入点。无法匹配的移动先标为删除与新增。
3. **P35.3 导航**。Worker 分页返回差异。双栏或侧栏支持键盘前后跳转、两侧高亮和滚动。缩放后按语义锚点重新求几何。任一侧修订变化则取消旧查询并提示重算。关闭比较释放只读会话，恢复焦点。
4. **P35.4 候选改动**。先用同一基线生成的两份静态候选验证比较器，再用 P34.1 的隔离候选验证在线预演。针对同源候选按工作表和坐标对照值、公式与格式，单列重算影响。按幻灯片与对象身份对照文本、几何和样式。对来源不明的对象显示新增或删除，避免按相同页码强行配对。

## 验收标准

- 用人工标注的成对输入检查段落增删、重复段、表格插行、仅加粗、组合字符与双向文字。相同内容仅拆 run 时正文差异为零。核对数量、类型、双侧范围和跳转位置。
- 使用私有 `docx-tracking.spec.ts` 和 `docx-p17-layout.spec.ts` 的已有操作验证修订显示、跨页定位。比较前后分别查询修订、历史和保存结果，确认零写入。
- 用相同显示值但公式不同的单元格、仅移动的形状验证候选差异。旧结果、取消、预算不足和单侧加载失败不得覆盖当前文档或显示“无差异”。
