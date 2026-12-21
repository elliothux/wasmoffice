# P23 Web 命令与 React SDK

通过稳定的组件、实例和命令接口嵌入编辑器。

状态为 `implemented`。功能优先级 P0。依赖 [P21](p21-typed-command-protocol.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#2](https://github.com/elliothux/wasmoffice/issues/2)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 起点与边界

[EditorStore](../../packages/web-core/src/editor-store.ts) 已管理版本和订阅。[EditorCommands](../../packages/ui/src/commands.tsx) 已有快照与目标检查。[控制器](../../packages/ui/src/controller.ts)持有候选文件和离开提示。先沿用现有编辑队列与原生输入。命令注册在本阶段完成，[P28](../p28-atomic-batches-and-plugins.md) 复用它。这里的 Web 命令用于交互，文档操作类型归 [P21](p21-typed-command-protocol.md)。

## 实施批次

### P23.1 共享控制器和命令

1. 在 P20 已迁移的 `packages/web-core` 命令和控制器上接通宿主注册、状态投影、目标捕获和候选文件替换。将确认弹窗、打印、翻译和 React Context 留给 UI 适配器。保留格式宿主处理输入、画布和无障碍节点。
2. 一次发布相关状态后通知订阅者。按钮从最新快照同步读取可用、选中、混合、值和禁用原因。相同状态复用引用。禁止每个按钮向 Worker 查询。
3. 声明式 `commands` 与命令式 `register` 共用按实例隔离的表。注册返回释放函数，拒绝重复 ID 和快捷键冲突（含初始化前已预留的内置与格式快捷键），按实例 ShadowRoot 处理事件。异步自定义命令的最终写入校验由调用方通过 `verify` 回调触发（注册表无法强制拦截未调用 `verify` 的任意宿主副作用）；内置 `undo`/`redo` 命令将 `verify` 透传到四格式编辑队列（DOCX 恢复分支在取消手势与执行前复核 `verify`，XLSX 与 PDF 刷新权威状态后均拒绝静默替换已验证修订，PPTX 在刷写备注草稿前先验证目标并在存在待提交草稿时拒绝历史命令），`save`/`copy` 仅作用于活动快照且不推进修订。卸载、换文档、IME 组合和手势锁期间按现有规则拒绝或取消。
4. 给四格式 `web` 入口提供相同的挂载、订阅、打开与释放语义。资源配置复用 [assets](../../packages/wasm/src/assets.ts)，先支持本地目录与显式引擎、Worker、字体。版本化远程预设归 [P35](../p35-sdk-distribution.md)。

### P23.2 React 公共接口

- React 19 的 `ref` 和 `onReady` 给出同一已就绪实例。初始 `document` 只负责初始化，后续显式 `open` 经过保存提示。卸载清空 ref，过期初始化不得覆盖新实例。
- `EditorSlotContext<E>` 提供格式收窄的 `editor`、实例方法、命令与 `showTask`。无活动文档时明确区分不可用状态。插槽只调用公开能力。面板关闭恢复焦点与选区。
- 同步更新 `examples/dev/formats.ts`、`examples/web-sdk/app.js` 和 `react.tsx`、开发说明、SDK 合同、私有 `tests/support/ui-host-source.ts` 和 `tests/integration/ui-package.test.ts`。

### P23.3 默认资源与保存合同

1. 从 [P20 的目标组件](p20-sdk-package-boundaries.md#p201-从调用方确定接口)开始。不传 `resources` 时使用同源默认静态目录与显式安装步骤生成的清单。支持自定义目录或显式引擎、Worker、字体与 profile。部署工具按格式复制同一构建的文件，提供子路径示例。资源不齐时报告缺失项，不能偷偷切到 CDN。
2. 保留 `document`、`mode`、`onReady`、`onChange`、`onError`、`onSave` 的调用方式。以 [现有类型](../../packages/ui/src/types.ts)和[编辑器输出](../../packages/web-core/src/editor-state.ts)为起点，在 P20 就确定字节、Blob、流的区分方式与保存确认语义。宿主回调成功且输出消费完整才推进保存屏障。取消或失败保持脏状态。
3. 在 `examples/react-sdk` 用同一组件测试普通文件、固定版本 URL 与空白文档。渲染期间不创建 Worker。组件挂载后才加载当前格式。React 包不导入 Node 内置模块。验证开发与生产构建、资源替换、Strict Mode 重挂载、多实例与关闭后的资源回收。

## 验收标准

- 根目录 `bun run typecheck` 与 `bun run build`。普通 JS 不安装 React 即可调用领域 Web 入口。四个 React 子路径各挂载一次。类型检查拒绝跨格式误调。检查旧导出已删除。
- 在 `test-lab/` 扩展 `react-sdk.spec.ts`、`web-sdk-ui.spec.ts` 和 `ui-package.test.ts`。Strict Mode 重挂载、两个实例同名命令、注销重装均只执行一次。卸载后无监听与陈旧 ref。
- 中文组合输入时快捷键不抢占。命令等待期间换选区或换文件，旧命令零写入。取消离开、替换失败保留原草稿。成功路径编辑、撤销、保存重开与焦点恢复均成功。

## 已验证结果

- `packages/web-core` 提供共享命令注册表 `EditorCommandRegistry` 与无框架 `mountWebHost`；四格式 `@wasmoffice/<format>/web` 导出统一 `mountWebEditor`。
- `packages/react` 接入 React 19 `ref`、`StrictMode` 可逆副作用、`EditorSlotContext<E, F>` 与可选 `resources`（默认读取同源 `/wasmoffice/asset-manifest.json`，不回退 CDN）；`packages/ui/src/types.ts` 提供 `editorFontProfile` 读取已加载字体配置；`packages/web-core/src/download.ts` 实施流式保存完成确认屏障（未消费完抛出 `DocumentError("incomplete-save")`）。
- `examples/react-sdk` `tsc`（0 错误），以及 Chromium `p23-sdk-lifecycle.spec.ts`（7/7，含默认清单 404、`incomplete-save`、四格式无框架 `mountWebEditor`、资源篡改/路径越界、并发 `open()` 竞态、React 19 `StrictMode` 同实例/双实例隔离与回调 `ref` 清理）、`p23-regressions.spec.ts`（3/3，含旧实例释放异常保留新节点、预留命令与 `verify` 校验、清单结构校验与初始化冲突清理）、`react-sdk.spec.ts`（2/2）、`sdk-deployment.spec.ts`（2/2）、`web-sdk-ui.spec.ts`（6/6）通过。
