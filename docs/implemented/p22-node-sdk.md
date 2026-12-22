# P22 Node.js SDK

从 Node.js 打开、编辑、保存与转换四格式文件。

状态为 `implemented`。功能优先级 P0。依赖 [P21](p21-typed-command-protocol.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 边界与起点

按 [P20](p20-sdk-package-boundaries.md) 的调用样例和 [P21](p21-typed-command-protocol.md) 的类型产物实现 `packages/node`。目标是 Node 26 ESM。开发者无需自己解析 Wasm 路径、配置浏览器 Worker 或安装 React。复用 [无浏览器验证](r2-architecture-and-performance.md#无浏览器核心验证)。CLI、Native 和其他语言后端不阻塞此次交付。

## 实施批次

### P22.1 资源与会话

1. 从已安装的 `@wasmoffice/wasm` 解析对应格式文件。加载器核对构建身份。按格式复用编译结果，隔离文档状态、预算和字体配置。服务端并发任务使用有界调度。不能仅给同步耗时调用套一层 Promise 就声称不会阻塞。
2. `open` 接受本地路径、字节或显式随机读取器。路径按文件预算决定整读或区间。不得把不可信字符串识别成远程地址并主动联网。定义字节复制、文件关闭和读取器所有权。`create` 创建空文档。需要排版时支持显式字体包和 profile，字体缺失返回可定位诊断。
3. 单会话按提交顺序执行。高层方法自动串接修订。底层 `execute(command)` 保留显式修订、权限和类型化结果。所有公开异步方法使用一致的取消与错误合同。`close()` 可重复调用，关闭后操作返回明确错误。

### P22.2 四格式首批方法

以下为计划中的调用名。由 MoonBit 的会话或组合操作实现格式语义。每个方法保留一份真实消费样例和拒绝用例。

| 入口 | 业务调用 | 重点核对 |
| --- | --- | --- |
| `Docx` | `extractText`、`replaceAllText`、`fillTemplate`、`exportPdf` | 跨 run 文本、受保护控件、替换次数和未改格式 |
| `Xlsx` | `sheets`、`getCell`、`setCell`、`setFormula`、`recalculate`、`exportPdf` | 表身份、A1 地址、文字与公式区分、跨表重算和错误值 |
| `Pptx` | `slides`、`replaceAllText`、`replaceImage`、`exportPdf` | 页面及对象身份、图像来源、版式与母版 |
| `Pdf` | `pages`、`extractText`、`search`、`rotatePages` | 页序、文字坐标、只读与签名保护 |

组合编辑必须具备整次校验和失败回滚。先复用格式已有事务，不能通过循环提交多个独立编辑伪造原子性。超出格式能力时明确拒绝。通用插件批处理归 [P34](../p34-atomic-batches-and-plugins.md)。

### P22.3 保存与释放

`save(path, options?)` 写入同目录临时目标，校验完整并成功落盘后才提交。默认拒绝覆盖，显式覆盖也要保护源身份和并发修改。`saveBytes()` 受内存预算限制。`saveTo(target)` 遵循背压和完成确认。目标不支持回滚时须说明部分写出风险。导出 PDF 不推进原格式保存修订。失败、取消及关闭时释放资源，允许用户在原会话重试可恢复错误。

## 验收标准

- 在 `examples/node-sdk` 提供四格式 ESM 与严格类型消费。仅用公开入口，关闭 DOM 类型库。逐格式打开、查询、修改、撤销重做、保存重开。Office 导出 PDF 由 qpdf 和 Poppler 复核。原生 Office 包独立检查关系及未改资源。
- 每种格式验证至少一个错误和一个保护或预算边界。覆盖大偏移区间、慢输出、取消、权限拒绝、同名目标、异常释放和双会话隔离。失败后不破坏原件或确认修订。
- 复用 P20 的 DOCX 样例，确认示例代码无需改变导入和调用方式。不得从源码目录、测试工程、浏览器或网络取得运行资源。单独的归档消费见 [P24](p24-sdk-local-delivery.md)。

## 已验证结果

- `packages/node` 基于有界 `node:worker_threads` 线程池（最多 4 个 Worker）实现 `Docx`、`Xlsx`、`Pptx`、`Pdf` 全部 18 个高层操作及统一更新修订的底层 `execute(command)`（含 `replaceAllPptx` 返回的 `state.revision`）。支持本地路径（`O_RDONLY | O_NONBLOCK` 打开后再经 fd `stat`，避免 POSIX FIFO 阻塞）、字节或随机区间读取（父进程预分配 `sessionId`、统一输入分类防止带 `fd` 对象绕过密码检查、严格校验并复制回执缓冲区、无原型对象安全错误转换与失败回退终止 Worker）、队列内已接受操作在 `close()` 时继续完成同时拒绝新调用、提交或取消由 Worker 确认后再结算 `AbortSignal`（覆盖 `beginStream` 后、尾块读取后与 PDF 让出期间的清理）、异步 Promise 参数校验、`replaceImage` 与低层 `replacePptxObjectImage` / Bridge 统一的 32 MiB 上限预检、不推进修订的 PDF 导出（XLSX 导出前检查 `has_pixels` 并在缺失像素时解码）、非区间 `savePdf` 下传 `maxBytes` 限额并在 `check_source_output_size()` 中保守预估 xref 表、trailer 字典与间接对象（防止大 trailer 漏估；保守估算可能提前拒绝贴近上限的已编辑文档）、PDF 多页 `"\f\n"` 分隔与在 `pdf-work-pending`/`source-range-required` 下续跑的区间提取、跨页搜索/提取累计输出预算、ASCII 不区分大小写 `matchCase` 检索、密码参数转发/不支持拒绝，以及 `Xlsx.setCell` 字符串字面量写入（`literal: true`；公式请用 `setFormula`）。
- `save(path, options?)` 单次校验目标并分离原始源身份与各路径最近一次会话成功提交身份（允许同会话连续覆盖，尽力检测外部修改或删除）；新建与 `overwrite: false` 通过原子 `link` 提交，覆盖既有文件在可移植 Node.js 下于 `rename` 前复核目标快照并再次检查取消信号（Node 无原子 CAS `rename`，不承诺消除最终窗口竞态或同长度保留 mtime 的原地写入）。`saveTo(target)` 要求 Node `Writable` 确认 `finish`/`writableFinished` 后才判定成功，背压等待、已写入后取消或 `end()` 阶段取消时均销毁挂起目标，Web `WritableStream` 在每次 `pullChunk()` 后与 `writer.close()` 前复核取消并对 `writer.abort()` 设有限超时；拒绝符号链接、UNC/设备路径与异常 URL，非层级 URI 及解析失败的畸形 URL 仅回显 scheme 与 `[redacted]` 避免泄露负载或凭据。
- `modules/ffi-native/src/native-bridge.mbt` 在复制附件字节前预检累计 `@common.InputByteBudget`。
- 验证覆盖 `wasmoffice/protocol/common`、`wasmoffice/sdk/{docx,xlsx,pptx,pdf}`、`wasmoffice/ffi-native`、`examples/node-sdk` 无 DOM 严格 `tsc`，以及 `test-lab/tests/integration/node-sdk.test.ts` 与 `node-sdk-regressions.test.ts`（含 >4 并发区间打开与保存重开、连续覆盖与冲突、`EEXIST` 严格检查、队列关闭、`_final()` 提前关闭、背压取消销毁、Web 尾块取消、覆盖前取消、卡死 Web `abort()`、区间读取中取消与恢复、分离缓冲区、无原型拒绝、伪造 `fd` 拒绝、`data:` 与多斜杠畸形 URL 脱敏、FIFO 拒绝、XLSX 合并单元格/显示值/encoded-only 图片导出与 `/Subtype /Image` 核对、PDF 多页分隔/区间续跑/已编辑与大 trailer `maxBytes`/超长数组预检与 Node 查询投影一致性）。
