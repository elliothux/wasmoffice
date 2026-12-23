# P29 运行时兼容与第三方嵌入

宿主在加载前探测能力，离线嵌入编辑器并在保存失败后恢复。

状态为 `implemented`（已随 `0.0.2` 发布至 npm 并经 Full CI `51152301749` 通过；WebView2/Safari/WKWebView 未测）。功能优先级 P1。依赖 [P24](p24-sdk-local-delivery.md)、[P26](p26-unified-document-api.md)、[P27](p27-headless-rendering.md)、[P28](p28-structured-extraction.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 当前证据与目标

[P22](p22-node-sdk.md) 至 P24 已在 Node.js 26 ESM、React 19 和 Chromium 完成声明范围。当前浏览器验收仍限 Chrome/Chromium。下表是计划，未取得对应宿主证据前不得扩大支持声明。Bun 执行构建脚本不能证明 SDK 可用。WebView2 和 WKWebView 也要分别记录宿主行为。

| 环境 | 按层检查 | 当前边界 |
| --- | --- | --- |
| Node.js 26 ESM | 包解析、线程池、文件和区间源、四格式、P27 绘制、P28 提取 | 原有读写见 P22/P24，新增入口待验 |
| Bun | 相同 ESM 消费源码，分别测 WasmGC、Worker、随机读、取消和保存替换 | 候选。按具体版本及功能登记 |
| Chromium | 无 UI Worker、普通 JS、React 19、SSR 后挂载与离线保存 | 现有默认验收环境，扩展场景待验 |
| WebView2 | 在真实 Windows 宿主记录 Runtime 与 SDK 版本、虚拟源、资源、输入法、挂起恢复、宿主写入 | 计划专项，当前不执行 Windows 验收 |
| Safari | 实机版本、Worker 和字体、输入与剪贴板限制、文件下载、内存回收 | 计划专项，当前不声明支持 |
| WKWebView | 分别记录系统、设备、容器与来源，验证消息桥、后台恢复、文件交接和内存压力 | 计划专项，不继承 Safari 结论 |

各行分别登记启动、读取、绘制、编辑、保存与恢复。记录版本、系统、设备、资源清单、样本、实测日期、结果和失败原因。未测、实测通过、有限通过与明确失败分开。超出当前验收范围的宿主待范围开放后在真实环境重复下列流程。先在 Bun 用同一份 ESM 脚本对照 Node，再在 WebView2 中加载同一离线网站。最后分别在 Safari 和 WKWebView 用同一文件执行挂载、输入、切后台、恢复和写回。逐层记录首个失败点、最小复现和仍可用的能力。P29 的现行完成条件是基线通过、探测与拒绝可复现、其余条目如实标识。新增宿主须单独通过后才能标支持。

## 调用合同

```ts
import { probeRuntime } from "@wasmoffice/wasm";

const report = await probeRuntime({ target: "web", format: "docx", signal });
if (!report.canView) return showReason(report.diagnostics);
const { OfficeEditor, OfficeViewer } = await import("@wasmoffice/react");
const Component = report.canEdit && writable ? OfficeEditor : OfficeViewer;
```

在客户端挂载钩子内调用。Node 和 Bun 从 `@wasmoffice/node` 调用同一探测合同，选择 `target: "server"`。报告分开列出平台能力、资产状态、缺少的条件和可重试性。与 P26 文件权限求交集。禁用保存不意味着可静默丢弃编辑。只读也不允许时交回宿主，禁止自动上传文件或切到远端转换。

## 实施批次

### P29.1 探测与服务端

在 [加载器](../../packages/wasm/src/loader.ts) 用最小可执行探针验证 WasmGC、JS 字符串内建、编译选项、Worker 消息和二进制往返。分开探测绘制表面、字体、输入法事件、流和随机读取。Node 独立探测线程与文件目标。区分运行时不支持、策略拦截、资源损坏和可恢复 I/O。不得按 UA 或全局对象存在性承诺支持。缓存按环境、来源和构建身份隔离，取消和失败不缓存成功。

### P29.2 框架、资源和策略

- 沿用 P23 普通 JS 挂载和 React ref。提供无框架、React StrictMode、SSR 服务端预渲染后客户端动态导入，以及 Vue/Svelte 生命周期配对示例。服务端只渲染占位容器，导入不读 DOM、不启动 Worker。路由切换、双挂载、隐藏恢复和并列实例复用现有释放协议。独立框架封装与原生客户端研究归 [P45](../p45-client-adapters.md)。
- 复用 P24 的本地资源复制、[部署策略](../../apps/website/src/content/docs/zh/docs/deployment.md)及清单校验。在根路径和子目录各测一次。显式传递同源资源基址、字体配置及每响应 `styleNonce`。测试正确 MIME、Worker 策略、Wasm 编译许可、字体缺失、断网和旧缓存。资源失败说明具体环节，禁止自动放宽 CSP。
- 对未来 WebView 宿主只接受允许来源、明确会话和调用 ID 的消息。限制载荷，校验回执版本，禁止任意本地路径或执行字符串。系统对话框、授权、文件句柄与写入结果归宿主。

### P29.3 保存和释放

按 [保存合同](../references/formats/shared.md) 固定文档身份、目标和修订。宿主完整消费并校验输出后才确认。拒绝、只读一块、超时、写满、取消和迟到回执均保留未保存标记与重试入口。写入期间再编辑不清除新修订。离开前等待用户选择，取消离开继续原会话。卸载停止新工作、终止未提交流、解绑监听和释放自有 Worker。恢复时核对最后确认日志，不能重复外部写入。

## 验收标准

1. 使用 P24 的两个独立工程。Node 26 和 Chromium 离线打开 P16–P19 各一份原件，分别提取、绘制、编辑、保存、对端重开。检查公式、对象、字体风险、批注和未改部件。保留其他运行时相同输入与复测步骤，每个宿主独立出结论。
2. 关闭外网，检查加载记录只有指定同源目录。沿用 P24 清单 256 KiB、单 Worker 8 MiB、单 Wasm 资源 32 MiB 的加载防线，另遵守引擎构建预算。用超一字节、错 ABI、坏摘要、拦截 Worker 和错误 nonce 检查诊断。模拟缺能力仅验证降级逻辑。
3. 在两个实例间运行 20 次挂载、输入、切换、取消和卸载。统计 Worker、监听器、对象 URL、未决回调与资源预留，释放后回到基线。强制中断一次保存，再恢复并重试一次，核对原文件、脏状态、已确认副本和重放次数。检查键盘、焦点与 IME 不串实例。
4. 根目录 `bun run build`、`bun run pack:sdk`。在 `test-lab/` 扩展并执行 `bun run test:browser -- tests/browser/p23-sdk-lifecycle.spec.ts tests/browser/p24-cross-end-delivery.spec.ts --reporter=list`。把逐项证据交给 [P30](../p30-sdk-distribution.md) 的版本矩阵。

## 工作树实现与本地验收（2026-12-22）

- **工作树实现**：
  - 实现 [probe-runtime.ts](../../packages/wasm/src/probe-runtime.ts)、[probe-runtime.ts](../../packages/node/src/probe-runtime.ts)、[assets.ts](../../packages/wasm/src/assets.ts) 的 `staticAssets`/`cdnAssets`，以及 [host-bridge.ts](../../packages/web-core/src/host-bridge.ts)。
  - 在 React 各格式文件中接入基于 SHA-256 的 `contentVersion` 追踪。
- **本地与 `test-lab/` 验收**：
  - Node 26.15.1（`runtime.kind: "node"`）与 Bun 1.5.0（`runtime.kind: "bun"`）通过 P29.1–P29.3：`probeRuntime`、`staticAssets`/`cdnAssets` 负例与 0 远程请求、`host-bridge` 来源/路径遍历/脚本/畸形载荷校验；Chromium 清单与字体负例测试均被 CLI 与 `resolveBrowserResources` 拒绝。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）通过：`p25-p29-sdk.test.ts` 中 P29 通过（Bun 工作区从 `@wasmoffice/wasm` 导入 `DocumentError` 完成 `assets` 校验）；`p26-p30-unified-sdk.spec.ts` 浏览器资产负例校验通过；`sdk-deployment.spec.ts`（2/2）通过。
- **正式发布与未验证边界**：
  - 已随 `0.0.2` 发布至 npm（[Release SDK run `51158362102`](https://github.com/elliothux/wasmoffice/actions/runs/51158362102)，[Full CI run `51152301749`](https://github.com/elliothux/wasmoffice/actions/runs/51152301749) 1,613 条浏览器用例全绿）。
  - 仍超出当前验收范围且未验证：`WebView2`、`Safari`、`WKWebView`、Bun 浏览器与打包器应用。
