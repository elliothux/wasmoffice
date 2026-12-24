# P37 原生字节接口与 CLI

无浏览器批量检查、提取、编辑和转换。

状态为 `planned`。功能优先级 P2。依赖 [R2](implemented/r2-architecture-and-performance.md)、[P21](implemented/p21-typed-command-protocol.md)、[P34](implemented/p34-atomic-batches-and-plugins.md)、[P26](implemented/p26-unified-document-api.md)、[P28](implemented/p28-structured-extraction.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与目标

沿用 [R2.3 无浏览器探针](implemented/r2-architecture-and-performance.md#无浏览器核心验证)。先用 CLI 验证四格式诊断、提取、编辑与转换，再给 [P38](p38-native-raster.md) 接入宿主。CLI 复用 [P21](implemented/p21-typed-command-protocol.md) 的命令和 [P34](implemented/p34-atomic-batches-and-plugins.md) 的批次。`inspect` 与 `extract` 分别沿用 P26 的风险诊断和 P28 的结构、版本与位置，不另建 CLI 数据模型。普通转换无需 AI、React 或浏览器。参考 [ONLYOFFICE x2t](https://github.com/ONLYOFFICE/core/blob/3250a848ee4ef20c2fb8c38dc86350ec579124b8/X2tConverter/src/main.cpp)。

### 实现归属

在 `modules/bridge` 保留一份格式分发。将 Wasm 字节页和 native 指针实现限制在各自目标文件。CLI 单独处理路径、输入输出、退出码与诊断，禁止重新实现格式转换。

## 实施批次

### P37.1 分离目标相关传输

2026-12-09 macOS arm64 记录显示 native 可编译核心依赖，[字节桥](../modules/bridge/src/common/byte-transport.mbt)的四段 inline wasm 报 4156。[P20](implemented/p20-sdk-package-boundaries.md) 已负责抽离字节原语。本阶段复核固定工具链，接入 native 传输和文件宿主。保留 WasmGC 的 64 KiB 暂存页、附件槽和 ABI 19 基线。浏览器加载器启用内建字符串后不得增加自定义宿主函数依赖。

native 首选 C 后端。固定工具链曾禁用 LLVM。传统 wasm 曾有内存声明、缺失 `abi_memory` 和 WASI 随机源问题。只在真实宿主受阻时评估其他后端。若 native 未通过，可用 `moonrun` 验证 CLI 业务流程，明确保留原生验收缺口。

### P37.2 C 接口与资源生命周期

定义版本查询、初始化、创建与关闭上下文、注册字体、请求与附件、提取输出和释放接口。公开头文件说明指针与长度、编码、错误归属、线程约束、借用截止点和分配者。入口先校验长度和总预算。调用后不得悬挂宿主输入引用。输出在下次调用前复制或明确转移所有权。会话串行执行，独立上下文可并发。

宿主按路径、字节或随机读取器提供输入。遵守实际格式预算与缺区间协议，偏移避免截断。字体和 profile 显式注入。输出经临时目标、完整校验与原子提交。取消清理候选。跨进程恢复复用已确认事务，校验源、构建与字体。

### P37.3 命令行

| 拟提供入口 | 输出与失败约定 |
| --- | --- |
| `inspect`、`extract` | 格式、保护、诊断、结构或指定范围文本。标准输出只含约定结果，诊断到标准错误 |
| `exec` | 接收受限结构化操作，支持只预演。每个文件一次批处理，禁止求值任意脚本 |
| `convert` | 按格式合同提供 Office 到 PDF、文档到 HTML/Markdown、表格到 CSV、PDF 到已支持 Office 或文本格式。其他组合明确拒绝 |

统一退出码类别，区分参数、输入、保护、预算、输出与内部失败。批处理按文件返回成功与失败，任一失败整体返回非零。默认不覆盖已有目标。显式检查输入输出同路径和别名。

## 验收标准

- 对四格式分别运行只读、修改、保存重开和损坏或受保护对照。固定字体下与 Node 探针比较文本、计算、布局和图像。Office 输出用 qpdf、Poppler，Office 包用独立 ZIP/XML 核验。
- 用 C 最小消费程序复核零长度、错误槽、超预算、重复创建释放、并发字体隔离与大偏移。终止写出后原文件仍可打开。原生路径须有实际调用证据。
- 根目录重新构建，在私有目录 `bun run test:p16-core` 检查 WasmGC 入口。保存首批 CLI 参数、退出码、构建后端和资源峰值到开发与测试说明。
