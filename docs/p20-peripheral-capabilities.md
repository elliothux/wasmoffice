# P20 次要与外围能力接入

状态为 `planned`。本阶段对应[路线图](references/roadmap.md)的功能优先级 P2。四格式已交付能力见[格式合同](references/formats.md)。在 [P15–P19 核心能力与兼容补齐](references/roadmap.md#后续阶段与顺序)及 [P21.1 无浏览器核心闭环](p21-cross-host-runtime.md#p211-无浏览器核心独立性闭环)的基础上接入外围功能。核心事务与保护沿用 [R2](implemented/r2-architecture-and-performance.md) 与 [R3](implemented/r3-retained-scene-and-quality-gates.md)。

## 用户结果与范围

1. **原生文档比较（Diff）**：用户在 DOCX（及后续扩展的 XLSX）中对比两份文档版本，核心直接计算段落、表格与格式差异，生成结构化差异列表与可视化高亮，不依赖外部 DOM 比对。
2. **AI 结构化命令接入**：宿主可将 AI 模型或 Agent 接入编辑器，通过类型化查询读取文档语义摘要，并通过统一 `execute(command)` 提交可撤销、受保护规则约束的编辑事务。
3. **宿主辅助服务接口（OCR / 校对 / 引用）**：纯扫描 PDF 页面或图片可通过宿主提供的 OCR Provider 生成可搜索/可转换文本层；拼写校对与 Zotero 等外部引文库通过标准回调接入。
4. **PDF 数字签名状态与签署接口**：读取并展示 PDF 已有数字签名范围与篡改状态；支持宿主注入外部证书/签名器完成摘要计算与增量签署写回。
5. **协作原语准备**：定义基于核心操作日志的增量事务序列化、版本冲突检测与重连重放合同，不绑定特定后端传输服务。

## 代码归属与参考

`modules/formats` 持有文档比较、权限、事务、资源及源写回。`packages/web-core` 与各格式 Worker 复用核心命令和日志，`packages/ui` 管理交互。宿主显式提供模型、OCR、校对、证书与网络存储。

查看 `references/onlyoffice/DocumentServer/sdkjs/word` 的文档比较和 `references/onlyoffice/DocumentServer/core/PdfFile` 的 PDF 编辑接口。`references/genoffice` 提供默认应用的校对、批注和辅助交互参考。[ONLYOFFICE Word](https://github.com/ONLYOFFICE/sdkjs/tree/b2f0aa1d5ca8c82e827ff3af6577d8edf913a2e7/word) · [ONLYOFFICE PDF](https://github.com/ONLYOFFICE/core/tree/3250a848ee4ef20c2fb8c38dc86350ec579124b8/PdfFile)

## 分批实施计划

| 批次 | 用户结果 | 核心（MoonBit/Wasm）职责 | 宿主（TS / 外部 Provider）职责 | 足够检查 |
| --- | --- | --- | --- | --- |
| P20.1 原生文档比较（Diff） | 输入基准与目标文档，展示段落/表格增删改差异并定位跳转 | 树与段落序列比对、LCS 差异对齐、两侧同步几何定位 | 双栏或差异面板展示、滚动联动与差异项跳转 | 含段落增删、格式修改、表格变动的 DOCX 比对与定位检查通过 |
| P20.2 AI 命令与批量事务协议 | AI 可读取文档上下文并执行组合编辑，支持一键撤销与权限拒绝 | 提供结构化上下文快照与原子批量命令事务（Batch Transaction），执行全套保护校验 | 维护模型连接、提示词、流式 UI、用户确认与密钥管理 | 批量命令成功提交、中途失败原子回滚、只读保护拒绝及单步撤销重做检查通过 |
| P20.3 OCR 与校对 Provider 接入 | 扫描件 PDF 可识别出文字并参与搜索/复制/转 Office；文档支持自定义校对标记 | 校验并合成 OCR 识别出的定位文本层（透明文字或结构化重建）；维护校对诊断区间 | 提供 `OcrProvider`（Wasm 组件或远程服务）与 `ProofingProvider` 实现 | 扫描页 PDF 经模拟/本地 Provider 注入后完成搜索、复制与转 DOCX 检查；无 Provider 时优雅降级 |
| P20.4 PDF 数字签名检查与增量签署 | 查看签名覆盖范围与字节完整性；通过宿主签名器追加增量签名 | 解析 `/Sig`、`/ByteRange`、计算指定范围哈希、生成增量更新（Incremental Update）签名占位与回填 | 提供证书链验证、私钥/KMS 签名回调与签名状态面板 | 已有签名文档保护、ByteRange 核验、增量签署后原对象零改动及外部工具验签检查通过 |
| P20.5 协作事务原语与冲突恢复 | 多端或外部并发编辑可通过确定性事务同步并处理版本分叉 | 确定性命令序列化、基准 `revision` 校验、本地未确认事务重放（Rebase）或冲突拒绝 | WebSocket/RTC 传输、身份光标呈现、会话鉴权与持久化存储 | 双会话并发编辑、乱序到达、冲突回滚与断线重连状态一致性检查通过 |

## 架构边界与安全约束

1. **禁止绕过核心直接改模型**：AI、OCR、校对与协作同步均不得在 TS 层直接拼接 XML 或修改 Canvas；所有文档变更必须通过 MoonBit 核心事务提交，保留完整的 `revision`、撤销历史与资源预算检查。
2. **零隐式外发**：SDK 核心与默认 UI 不内置任何硬编码 API 端点、遥测或第三方云调用。未配置对应 Host Provider 时，编辑器隐藏或禁用对应外围入口，核心本地编辑功能 100% 正常可用。
3. **原子性与可恢复**：AI 批量操作或外部 Provider 返回非法坐标、越界文本或受保护区域修改时，核心原子拒绝整次事务，原文档会话与未保存修改不丢失。
