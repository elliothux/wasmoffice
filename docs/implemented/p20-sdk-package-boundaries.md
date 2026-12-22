# P20 SDK 目录、包边界与公开接口

完成 MoonBit 与 npm 包重组，确定业务项目使用的调用方式。

状态为 `implemented`。功能优先级 P0。依赖 [R2](r2-architecture-and-performance.md)、[G4](g4-office-sdk-productization.md)、[P15](p15-streaming-runtime-and-recovery.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#2](https://github.com/elliothux/wasmoffice/issues/2)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 交付边界

先完成仓库重组，再实现 [P21](p21-typed-command-protocol.md) 的四格式类型生成。[P22](p22-node-sdk.md) 和 [P23](p23-web-commands-and-react.md) 从这两项完成后的公开入口接入。当前能力见[开发说明](../references/development.md)。

## 实施批次

### P20.1 从调用方确定接口

先在独立消费工程写出预期调用。覆盖 Node ESM、严格 TypeScript、React TSX、无 React 的 Web 与同步核心。核对现有高层能力和低层操作，明确哪些类型是公开合同。把接口选择、失败语义和对应的最小消费代码一起审阅后再迁移。此时只验证设计，不发布占位实现。

```ts
import { Docx } from "@wasmoffice/node";

const doc = await Docx.open("input.docx");
try {
  await doc.replaceAllText("{{name}}", "Elliot");
  await doc.save("output.docx");
} finally {
  await doc.close();
}
```

```tsx
import { useRef } from "react";
import { DocxEditor, type MountedEditor } from "@wasmoffice/react/docx";

export function Editor({ file }: { file: File }) {
  const ref = useRef<MountedEditor>(null);
  return <DocxEditor ref={ref} document={file} />;
}
```

| 调用方可依赖的部分 | 首版约定 |
| --- | --- |
| Node | `@wasmoffice/node` 命名导出 `Docx`、`Xlsx`、`Pptx`、`Pdf`。异步 `open(input, options?)`、`create(options?)` 和会话方法。保存到路径或字节，显式关闭。不得让业务方自行加载 Wasm |
| React | `@wasmoffice/react/<format>` 导出对应编辑器、`mountEditor`、`MountedEditor`、`EditorOptions` 与保存输出类型。`ref`、`onReady`、插槽中的实例一致。初始 `document` 与显式 `open` 分工固定 |
| 自定义宿主 | 保留 `@wasmoffice/<format>/core` 同步会话、`/headless` 浏览器 Worker、`/web` 视图与 `/worker` 资源。Node 不复用浏览器 Worker 构造器。`@wasmoffice/ui` 供自定义控件使用 |
| 读写与错误 | 明确输入所有权、缺省值、字节与流、保存确认、权限拒绝、修订冲突、取消、释放和错误码。文档命令与 UI 命令分开。公开声明不泄露内部会话、二进制槽和宿主实现类型 |

默认在兼容的配置上增加可选项或新能力。若必须改变导入、参数、返回或语义，先在方案中说明影响与迁移，再一次更新实现、消费方和测试。拒绝通过重复入口维持两套旧接口。

### P20.2 MoonBit 目录与依赖

此前 [moon.work](../../moon.work) 只有 core、layout、formats、bridge，bridge 同时承担请求解码、会话分发、ABI 导出与字节交换。本次重组按下列职责拆分 8 个无环模块，保持四份单格式引擎与共享 SDK 会话内核。

| 目标目录 | 职责与允许的依赖 |
| --- | --- |
| `modules/core`、`layout`、`formats` | 保留格式模型、编辑、计算、布局和序列化。引擎内部不反向依赖 SDK 或宿主 |
| `modules/protocol` | 按公共与四格式组织公开数据、请求、结果、错误、预算和操作描述。无引擎内部引用、DOM 或目标相关字节指针 |
| `modules/sdk` | MoonBit 类型化会话和高层操作，依赖 protocol 与内部引擎。先跑通创建、打开、查询、一次修改和保存。不得公开格式内部 AST |
| `modules/bridge` | 将传输请求映射到 SDK 会话，处理修订回执、附件、输出槽与场景增量。移除目标特有的内联指令。内部目录与 mooncakes 发布名分开考虑 |
| `modules/ffi-wasm` | 四格式 Wasm 导出入口，依赖 bridge。接管[暂存页读写](../../modules/ffi-wasm/src/common/byte-transport.mbt)与对应目标配置。保留现行字节预算及 ABI 19 的一致性检查 |
| `modules/ffi-native` | 复用同一 bridge。先用最小字节往返验证编译隔离、错误与所有权。完整文件宿主、稳定 C 头文件和 CLI 归 [P37](../p37-native-cli.md) |

同步更新工作区、模块依赖、包导入、生成接口、工具链准备和 [Wasm 产物定位](../../tools/build-packages.mbtx)。接入层拥有目标特有入口，公共层接收受检数据。不得让 bridge 反向导入两个 FFI 目标。新增内部模块不代表新增公开 registry 包，外部可解析性归 [P30](../p30-sdk-distribution.md)。

### P20.3 npm 包、依赖与构建

1. 四格式 `src/react` 整体移到 `packages/react/src/<format>`，删除领域包的 `./react`、`./react/*` 及 React、React DOM、UI peer。公开格式子路径与对应声明一起构建。内部跨包访问使用明确列出的导出。收紧会将内部文件名暴露为业务 API 的通配路径。
2. `packages/react` 依赖四个领域包、wasm、web-core。React 与 React DOM 按项目固定 19.3.1，`@wasmoffice/ui` 使用同版必需 peer。共享 Context、Portal 和样式只保留一份。提取命令状态、目标校验和生命周期中与 React 无关的部分到 web-core。保留现有 IME 和焦点行为。
3. 建立 `packages/node` 的独立 ESM 构建与类型入口。先将 [Node 示例](../../examples/web-sdk/headless-node.mjs)的引擎资源解析与释放纳入内部实现。领域 `core` 和 Node 的运行时与声明导入图都不得要求 React、DOM、Canvas 或浏览器 Worker。包依赖与实际加载分别检查。
4. 更新根工作区、唯一 Bun 锁文件、tsconfig、清理和构建顺序、Worker 打包、样式扫描、资源复制、许可证与示例。按依赖图先构建底层和 UI，再构建领域、Node、React 与示例。一个格式的入口不能初始化其余引擎。
5. 一次迁完 `examples/dev/formats.ts`、`examples/web-sdk`、私有 `tests/support/ui-host-source.ts`、`tests/integration/ui-package.test.ts`、开发说明、格式合同与计划内代码链接。排查生成脚本、测试工具和历史路径中的工作区假设。删除旧路径与手写转发层。

## 验收标准

- 根目录 `bun run api`、`bun run build`、`bun run typecheck` 通过。各模块依赖无环。仅构建 WasmGC 不要求安装原生宿主。原生字节探针验证单独记录，未执行不得称为通过。
- 逐个检查四格式引擎导出、构建摘要、体积上限、加载器与 Worker 一致性。私有 `bun run test:p16-core` 对照 Node 与 moonrun 的原有结果。迁移前后的样例保存文件用独立工具核验。
- 仅依赖公开子路径的普通 Web 与 React 消费者可运行原有功能。旧领域 React 子路径不可解析。Strict Mode、四格式挂载、选区、保存与释放通过。Node 用无 DOM 类型环境加载内部探针，无浏览器全局依赖。
- 交付依赖图、导出清单、最终调用样例与逐项验收状态。P20 验证结构和原有能力。示例中新增的高层调用须在 P22、P23 对真实产物运行，P24 用原样消费代码独立复验。

## 已验证结果

- `moon.work` 已重组为 8 个无环模块：`core`、`layout`、`formats`、`protocol`、`sdk`、`bridge`、`ffi-wasm`、`ffi-native`。
- `modules/sdk` 将四格式共享内核置于 `modules/sdk/src/internal/*`，通过桥接内部适配器 `wasmoffice/sdk/host` 向 `modules/bridge` 提供共享会话核心与主要组合操作（`replaceAllDocx`、`fillDocxTemplate`、`getXlsxCell`/`setXlsxCell`/`setXlsxFormula`、`replaceAllPptx`、`replacePptxObjectImage`、`extractPdfDocumentText`、`searchPdfDocument`、`rotatePdfDocumentPages`、`prepare_pdf_image`、统一 `DefaultExportPdfBytes = 67_108_864`），`modules/bridge/src/common` 复用 `wasmoffice/protocol/common`，四个公开包 `modules/sdk/src/{docx,xlsx,pptx,pdf}/pkg.generated.mbti` 零 `wasmoffice/formats` 或 `model()` 泄漏。
- 9 个 npm 包（`wasm`、`web-core`、`ui`、`docx`、`xlsx`、`pptx`、`pdf`、`node`、`react`）通过根 [`sdk-release.json`](../../sdk-release.json) 统一版本 `0.0.1` 与 ABI `19`，四格式 React 组件迁至 `packages/react/src/<format>` 并收紧包导出；`packages/node/src/{docx,xlsx,pptx,pdf}.ts` 通过单次 RPC 调用对应 `bridge` 入口，并对 `query*` 返回保留轻量字段投影（`sheets`/`slides`/`pages`，已加 Node 高层与底层查询字段一致性断言）及显式 `literal: true` 字符串写入语义（见 [P22](p22-node-sdk.md)）。
- 根目录 `bun run api`、`bun run build`、`bun run check`、`moon test --target native -p wasmoffice/ffi-native`（1/1）与私有 `bun run test:p16-core`（Node WasmGC 5/5、moonrun）均通过。
