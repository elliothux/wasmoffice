# P24 Node.js 与 React SDK 本地交付

在两个独立工程安装归档，用同一份文件跨端往返。

状态为 `planned`。功能优先级 P0。依赖 [P22](p22-node-sdk.md)、[P23](p23-web-commands-and-react.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 完成定义

从当前仓库产出一组同版 npm 归档和可直接复制的消费示例。用独立 Node 与 React 项目证明能安装和使用。此阶段无 registry 登录、正式发布、域名部署或 Native 依赖。后续 [P35](p35-sdk-distribution.md) 复用这些候选产物。

## 实施批次

### P24.1 产物与入口核对

- 单一版本源驱动九个范围内的包。共享包为 wasm、web-core、ui。领域包为 docx、xlsx、pptx、pdf。业务入口为 node 和 react。devtools 不进入必装依赖。每个候选包声明精确的内部版本、有效导出与声明路径，附带许可和必要归属。
- 根目录执行 `bun run api`、`bun run build` 和 `bun run typecheck`。逐个在候选包目录执行 `bun pm pack`。检查每份归档的文件清单、模块依赖、声明引用和被打包资源。禁止包含私有样本、绝对路径与工作区链接。
- 引擎、Worker、字体映射和实际随包字体建立资产清单。校验 SHA-256、ABI、格式和版本。同一资源清单供浏览器复制工具和 Node 解析器使用。普通编辑不依赖 CDN。按许可决定随包字体，必要时记录宿主提供步骤。

### P24.2 独立消费

1. 在 `.temp/` 的独立工程中隔离工作区、祖先目录解析和开发缓存。使用本地归档锁定所有内部依赖。检查模块实际解析路径均在测试安装目录。示例源码不能包含工作区 alias、源码相对路径或手动修改 node_modules。
2. Node 工程只声明 Node 入口及必要的本地依赖解析配置。用 Node 26 运行四格式示例，严格类型检查不引用 DOM。检查依赖图和进程均未加载 React、浏览器 Worker 或原生动态库。
3. React 工程声明 React、React DOM、共享 UI 及 React 入口。验证 UI 单实例、生产构建、按格式加载、静态资源目录与子路径部署。普通业务调用不接触 ABI 文件名。另用无框架工程检查领域 Web 入口。
4. 归档出清单、校验值、本地安装步骤以及最小可执行示例。明确本地安装所需的 tarball 映射和 peer 依赖。对外发布前不把普通 registry 安装写成已可用。

### P24.3 跨端与 API 回归

用完全相同的业务源码先消费本地构建，再消费打包产物。保存入口名、公开声明、类型推断与关键调用行为作为后续发布的对照。消费检查覆盖扩展方法、命令、React props、ref、保存回调、错误和关闭。出现破坏性差异时定位到具体调用，先修复公开边界或重新审阅变更，禁止偷偷改消费样例规避检查。

## 验收标准

| 场景 | 可观察结果 |
| --- | --- |
| Node 写入 → React 编辑并保存 → Node 读取 | DOCX 两次文本修改都在。XLSX 公式及依赖值一致。PPTX 目标文字和资源保留。PDF 页旋转和批注可读取。逐个输出独立复核 |
| React 保存失败或只读取部分流 | 保留修改状态且可重试。原文件和已确认副本不变 |
| 临时替换引擎、Worker、类型声明或复制一份 UI | 对应资产、安装或消费检查失败，指出具体格式和包 |
| 删掉一个导出、改变方法结果或回调形状 | TypeScript 对照或运行用例失败。增添可选能力不要求业务方改代码 |
| 清空消费工程后重装 | 仅凭交付物与说明复现。Node 与 Chromium 均能离开原 checkout 的模块解析环境运行 |

复用私有 `ui-package.test.ts`、`react-sdk.spec.ts`、`sdk-deployment.spec.ts`。保留每端的安装版本、运行环境及结果。通过本阶段才能称 Node 与 React SDK 已可在其他项目使用。
