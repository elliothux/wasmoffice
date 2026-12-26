# P53 公开 DevTools 与开发期深度诊断 SDK

开发者可在本地开发与受控诊断场景按需接入公开的 `@wasmoffice/devtools`，观察编辑器状态、命令耗时、渲染脏区、插件、协作帧并在开发期演练故障恢复。

状态为 `planned`（尚未开始产品化改造，当前工作树仅保留私有快照原型 `packages/devtools`）。功能优先级 P2。依赖 [P23](implemented/p23-web-commands-and-react.md)、[P29](implemented/p29-runtime-embedding.md)、[P30](p30-sdk-distribution.md)、[P34](implemented/p34-atomic-batches-and-plugins.md)、[R3](implemented/r3-retained-scene-and-quality-gates.md)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 目标与边界

- **公开可选包**：将 `@wasmoffice/devtools` 升级为第 17 个公开 npm 包，按需安装。其余 16 个 SDK 包均不得依赖或引用它，继续保留 [tools/pack-sdk/main.mbt](../tools/pack-sdk/main.mbt) 对其他包引用 `@wasmoffice/devtools` 的拒绝规则。
- **生产零开销**：开发期私有深层探针统一放在 `@wasmoffice/web-core/devtools-bridge` 子路径下，通过 `package.json` 的 `"development"` / `"default"` 条件导出隔离。生产构建下 `default` 分支仅导出空操作常量，由打包器死代码消除，做到零字节残留与零运行时分支。
- **业务插件最小权限**：[`WebPluginContext`](../packages/web-core/src/plugin-types.ts) 保持现有收窄边界，不向普通业务插件暴露内部诊断字段、私有桥接或故障注入能力。
- **单一真源与格式安全**：MoonBit 核心继续拥有文档权威状态。DevTools 纯本地运行，不向外部服务传输数据，也不得绕过文件密码、加密保护或只读锁语义。
- **务实的本地可见性策略**：
  - 本地调试面板实时查看时，默认完整展示文档内容、命令参数、XLSX 公式与求值结果、剪贴板片段、插件载荷及 WOCB 解码帧，不做强制业务数据脱敏。
  - 超过 `64 KiB` 的二进制字段（如 `Uint8Array`）在列表中折叠为字节长度与 SHA-256 摘要，支持按需查看前缀字节或下载，避免渲染卡顿。
  - 鉴权 `token` 字段默认折叠遮蔽、点击即可明文查看，防止开发截屏或录屏误露测试密钥。
  - 导出 JSON 诊断报告时显式提供两种模式：`full`（完整本地复现快照）与 `redacted`（隐藏文档文本、大二进制与鉴权 Token，便于提交公开 Issue）。

## 架构与双层通道

`@wasmoffice/devtools` 对外提供三个入口，并把 `react` / `react-dom` 设为 `"^19.0.0"` 的可选 `peerDependencies`（`peerDependenciesMeta` 中标为 `optional: true`），避免非 React 宿主安装冲突：

| 入口 | 主要导出 | 适用场景 |
| --- | --- | --- |
| `@wasmoffice/devtools` | `mountDevTools` | 独立 Shadow DOM 浮窗/抽屉面板，支持多实例切换及无 React 的 `@wasmoffice/<format>/web`、`<wasmoffice-editor>` 宿主 |
| `@wasmoffice/devtools/plugin` | `createDevToolsPlugin` | 标准 `ReactEditorPlugin`（`panels`、`ribbonWidgets`、`canvasOverlay`），直接接入 React 19 编辑器 |
| `@wasmoffice/devtools/core` | `createDevToolsStore` | 零 React 无头采集器、有界环形缓冲（默认 500 条事件）与 `full` / `redacted` 报告导出器 |

双层数据通道按构建环境自动切换：

| 通道 | 启用条件 | 数据来源与能力 |
| --- | --- | --- |
| Tier 1（Public Mode） | 生产与开发皆可用 | 仅调用公开只读接口：`EditorSnapshot` / `subscribe()`、`probeRuntime()`、`asset-manifest.json`、`room.getSnapshot()` |
| Tier 2（Deep Dev Mode） | 仅 `development` 条件导出 | 通过 `@wasmoffice/web-core/devtools-bridge` 中的 `WeakMap<object, DevToolsHostBridge>` 反查实例私有桥接（含 500 条事件环形缓冲，随 `dispose()` 或 GC 自动回收）；生产构建下桥接返回 `undefined`，面板自动降级并标明 `Public Mode` |

不使用 `window.__WASMOFFICE__` 全局变量，也不在公开对象上增加 `dangerouslyGetInternals()` 属性。

## 实施批次

### P53.1 桥接底座、三入口与核心检查器

1. 在 `packages/web-core` 新增条件导出子路径 `./devtools-bridge`：`"development"` 指向 `dist/devtools-bridge.dev.js`，`"default"` 指向空操作桩 `dist/devtools-bridge.prod.js`。
2. 按 Day One 方式重构 [packages/devtools](../packages/devtools/package.json)，以 `mountDevTools`、`createDevToolsPlugin`、`createDevToolsStore` 替换现有 `setupDevTools` 原型，并同步更新 [examples/dev/app.tsx](../examples/dev/app.tsx)。不保留旧 API 兼容层。
3. 交付四个核心面板能力：
   - **Runtime & Assets**：`probeRuntime()` 结果、ABI 版本、当前已加载的 `.wasm` / Worker 清单（核查是否误加载其他格式或按需导入器）；Dev 模式追加字体注册表、回退链与实际命中字体。
   - **State & Model**：[`EditorSnapshot`](../packages/web-core/src/editor-state.ts) 实时差异、`contentRevision` 与 `savedRevision`、只读/降级/恢复原因；Dev 模式支持按需只读树（`inspect*Full`、大纲、公式依赖、PDF 签名覆盖区），点击节点调用 `reveal()` 高亮画布。
   - **Command & Worker Timeline**：公开命令与错误记录；Dev 模式接入 [worker-queue.ts](../packages/web-core/src/worker-queue.ts)、[worker-connection.ts](../packages/web-core/src/worker-connection.ts) 与 [transaction.ts](../packages/web-core/src/transaction.ts)，展示 P0/P1/P2 优先级、`coalesce`/取消标记、Wasm 执行耗时、附件槽字节数与事务预览/回滚。
   - **Export**：支持一键导出 `full` 与 `redacted` 两种 JSON 报告。
4. 将 `devtools` 加入 [tools/pack-sdk/main.mbt](../tools/pack-sdk/main.mbt) 与 [.github/workflows/release.yml](../.github/workflows/release.yml) 作为第 17 个可选发布包，继续保持禁止其他 16 个包引用 `@wasmoffice/devtools` 的审计规则。

### P53.2 渲染叠层与生态观测

1. **Render & Scene Overlay**：基于 `canvasOverlay` 与 [drawing-damage.ts](../packages/web-core/src/drawing-damage.ts)、[drawing-tile.ts](../packages/web-core/src/drawing-tile.ts)、[drawing-image-atlas.ts](../packages/web-core/src/drawing-image-atlas.ts)、[viewport-resource-budget.ts](../packages/web-core/src/viewport-resource-budget.ts) 私有探针，提供脏区闪烁（Paint Flashing）、保留 `FlatSceneBuffer` 节点边框与命中盒检查（节点 ID、内容哈希、指令字节范围）以及 Tile/Atlas/`ImageBitmap` 预算水位。
2. **Plugins / Providers / UDF**：对接 [plugin-host.tsx](../packages/ui/src/plugin-host.tsx)、[providers.ts](../packages/web-core/src/providers.ts) 与 [udf-runtime.ts](../packages/web-core/src/udf-runtime.ts)，展示已安装插件、能力声明、钩子耗时、`PluginRenderBoundary` 异常、OCR/校对/引文 Provider 请求流水及 XLSX 批量 UDF 挂起/恢复/重放状态。
3. **Collaboration（按需激活）**：仅在绑定协作房间时启用，对接 `packages/collaboration` 与 [collaboration-journal.ts](../packages/web-core/src/collaboration-journal.ts)，展示 `generation`、`headSeq`/`savedSeq`、WOCB v1 解码帧（`TX`/`ACK`/`SYNC`/`PRESENCE`）、离线队列积压、因果 DAG 与 MV-Register 冲突分支。

### P53.3 开发期故障演练台与扩展桥接

1. **Fault Injection Lab（仅 Dev 且须手动触发）**：对接 [recoverable-connection.ts](../packages/web-core/src/recoverable-connection.ts) 与 [recovery-journal.ts](../packages/web-core/src/recovery-journal.ts)，支持手动触发 Worker 崩溃（验证重放恢复）、模拟保存回调失败或流中断（验证脏状态保留）以及协作断网/`wrong-generation`/只读降级。
2. **独立弹窗与扩展桥接（可选）**：复用 `@wasmoffice/devtools/core` 评估独立浏览器弹窗或 Chrome DevTools Extension 面板桥接。

## 验收标准

1. **生产零开销与包边界**：在隔离消费工程的生产构建中核对产物，确认 `devtools-bridge.dev.js`、私有探针与故障注入代码已完全剥离（0 字节残留）；未安装 `@wasmoffice/devtools` 时其余 16 个包安装、构建与既有测试无回归；`tools/pack-sdk` 继续拒绝其他包引用 `@wasmoffice/devtools`。
2. **双入口与交互隔离**：在 Chromium 中验证 `createDevToolsPlugin()`（React 侧栏 + `canvasOverlay` 脏区/命中盒）与 `mountDevTools()`（无 React 的 `@wasmoffice/docx/web` 与多实例切换）。打开或操作 DevTools 时不破坏编辑器焦点、中文输入法、快捷键、撤销栈与未保存离开确认；大于 `64 KiB` 的二进制在面板中折叠展示不卡顿；`full` 与 `redacted` 导出结果符合预期。
3. **深层探针与故障恢复**：Dev 模式下命令瀑布正确记录 P0/P1/P2、`coalesce` 与取消状态；点击模型树节点可触发 `reveal()` 定位；手动触发 Worker 崩溃与保存失败后，恢复流程与脏状态保留行为符合现有单测与集成断言；协作面板仅在绑定房间后激活。
4. **代码与分发检查**：所有手写源码文件满足 `<= 1000` 行上限（`bun run check:lines`），严格 TypeScript 检查通过（`bun run typecheck`），并通过 `bun run pack:sdk` 与 `test-lab/` 分发集成验证。
