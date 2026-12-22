# P26 统一文档 API 与格式识别

网盘和文档管理系统用同一入口检查文件，按格式进入预览或编辑。

状态为 `planned`。功能优先级 P0。依赖 [P21](implemented/p21-typed-command-protocol.md)、[P22](implemented/p22-node-sdk.md)、[P23](implemented/p23-web-commands-and-react.md)、[P24](implemented/p24-sdk-local-delivery.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 调用合同（拟议）

保留 [Node 格式类](../packages/node/src/index.ts) 和 `@wasmoffice/react/docx` 等四个强类型子路径。通用入口按判别字段收窄到原对象，不增加第二组编辑命令。现有业务源码、返回值、保存确认与错误语义保持一致。以下新增入口尚未随 `0.0.1` 发布。

```ts
import { inspect, openDocument } from "@wasmoffice/node";

const info = await inspect(input, { mode: "quick", signal });
if (info.format === "unknown" || info.status !== "ok") throw new Error(info.status);
const doc = await openDocument(input, { signal });
try {
  const report = await doc.inspect({ mode: "full", signal });
  if (doc.format === "xlsx") console.log(await doc.sheets());
  if (doc.format === "docx") console.log(await doc.extractText());
  console.log(report.capabilities, report.risks);
} finally {
  await doc.close();
}
```

```tsx
import { OfficeEditor, OfficeViewer } from "@wasmoffice/react";

const source = { name: "contract.docx", bytes };
return canEdit
  ? <OfficeEditor document={source} onSave={persist} />
  : <OfficeViewer document={source} />;
```

`input` 沿用 [NodeOpenInput](../packages/node/src/io.ts)，远端区间读取由宿主提供。Web 接收原有文件输入，不解析本机路径。`persist` 仅在完整写入后确认。Viewer 禁用写命令、粘贴、拖入替换和保存，保留查找、导航和允许的复制。宿主仍负责权限。新建文件继续显式选择格式。

## 实施批次

### P26.1 识别与轻量检查

1. 在 `modules/core` 复用区间源、ZIP 目录和 OPC 关系解析。根据 PDF 签名及必要结构、OOXML 主部件关系和内容类型判定格式。后缀、文件名与 MIME 仅作提示。多主部件冲突、伪装 ZIP、加密容器、截断与未知输入分别报告。禁止猜格式后轮流调用四个打开器。
2. `modules/protocol` 描述 `format`、`status`、`metadata`、`capabilities`、`risks` 和检查深度。通过 bridge 暴露一个有界探测入口。验证探测代码能独立装载，记录额外下载字节。禁止为识别初始化四个引擎。Node 和 Web 共用探测结果，打开时再次校验源身份和格式。
3. `quick` 只读目录、必要头尾和小元数据。首轮测试配置累计读取 1 MiB、最多 32 次区间请求、元数据解压 256 KiB。超限返回 `incomplete` 和缺失项，禁止自动升级完整检查。已知值附来源，未检查的页数、工作表、标题、作者、日期和加密状态不能伪造为空或零。

### P26.2 完整检查与能力

- `inspect(input, { mode: "full" })` 借用一次临时只读会话，结束即关闭。`doc.inspect` 复用当前修订。分别返回原始属性、实际工作表及可见性、幻灯片、PDF 页数。DOCX 页数注明字体、布局配置和计算状态。绝不把文件自报数量当作实测结果。
- 按查看、编辑、保存、提取、绘制、导出分别报告支持、受限、拒绝或未知，附原因、影响范围和所需资源。区分源文件保护、格式限制与宿主缺能力。保真风险至少区分字体替代、只保留原件、显示降级、可能丢失和禁止写回。诊断含稳定代码、部件与建议操作，限制数量并报告截断。日志不带正文、作者值和口令。
- 复用格式预算和 `DocumentError`。未知类型可检查，强制打开须明确失败。取消和 I/O 失败不伪装成未知格式。检查不执行宏、不跟随外链、不写历史。

### P26.3 生命周期与按需 UI

在 `packages/node` 共用打开、保存、取消和关闭队列。关闭幂等，停止新操作，取消未提交请求并释放自有句柄，借用的 reader 归调用者。Web 复用 [候选切换](../packages/ui/src/controller.ts) 和 P23 的实例、订阅与 ref。只动态导入命中格式的组件、Worker、引擎和字体。候选就绪并通过未保存确认后再切换。连续换源只接收最后一次请求，失败保留旧文档和焦点。SSR 导入不得触发 DOM 或网络。构建脚本同步补导出和声明。

## 验收标准

| 输入和动作 | 通过条件 |
| --- | --- |
| 从[兼容性矩阵](references/compatibility.md)各取一份 P16–P19 原件，分别用字节、文件、区间源及错误后缀检查 | Node 与 Chromium 格式一致。独立核对 OOXML 主关系、元数据及 PDF 页树。记录轻量读取量和完整计数来源。完整检查前后修订、历史、原件摘要不变 |
| 受保护 PDF、无标题文件、双主部件、坏 ZIP、缺字、目录超过预算、第二次读取取消 | 校验逐项状态与风险。按上限和超一单位测试。拒绝编辑时 UI 与核心结果一致。取消后句柄回到基线，后续正常文件可开 |
| 外部 TS 工程沿用 P24 样例，新增判别联合正负例 | 收窄后得到原类型，未收窄调用 `sheets` 编译失败。旧入口原样通过。Viewer 的快捷键和实例均不能写 |
| Chromium 连续切换 A→B→C，B 延迟或失败，A 有未保存修改 | 拒绝离开仍显示 A。批准后仅 C 激活。检查请求列表、订阅释放、键盘焦点和保存失败重试 |

根目录执行 `bun run check:sdk`、`bun run build`、`bun run typecheck` 和 `bun run pack:sdk`。扩展 P24 隔离工程，在 `test-lab/` 执行 `bun run test:browser -- tests/browser/p23-sdk-lifecycle.spec.ts tests/browser/p24-cross-end-delivery.spec.ts --reporter=list`。后续绘制和结构化读取只在对应批次通过后声明能力。
