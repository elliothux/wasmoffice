# P44 多语言 SDK 绑定

从 Python 复用核心与二进制附件，按宿主扩展。

状态为 `implemented`（工作树已验证，未发布；Swift 因 Linux 缺少工具链标记为未验证）。功能优先级 P2。依赖 [P37](implemented/p37-native-cli.md)、[P38](implemented/p38-native-raster.md)、[P30](p30-sdk-distribution.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与限制

使用 [P37](implemented/p37-native-cli.md) 的原生接口、[P38](implemented/p38-native-raster.md) 的 Rust 消费结果、[P21](implemented/p21-typed-command-protocol.md) 的公开操作描述。先交付一个外部 Python 工程，确认第二种宿主能复用同一数据合同。首批支持查询、编辑、批次、区间读写与释放。新增语言逐个验收。业务逻辑与格式保护始终归 MoonBit。

### 实现归属

生成器扩展 P21 的操作描述，原生库与头文件由 P37 提供。每个绑定只保留该语言的类型映射、生命周期与 I/O。检查时在仓库 `.temp/` 下创建独立消费工程，禁用工作区解析，确保只从候选归档加载。

## 实施批次

1. **P44.1 生成与传输**。按实际公开类型生成请求、结果、错误、预算和枚举。Rust 用关联输出类型，Python 生成带泛型的命令和类型声明。区分字段省略、空值与空附件。偏移保持精确。二进制走原生字节槽。包装层负责分配、释放、异常转换与取消，避免把指针交给业务调用者。
2. **P44.2 Python 消费**。上下文管理器绑定会话。用路径、内存和随机读取器打开。注入字体与 profile。保存目标只有在输出校验和落盘后才提交。演示只读提取、公式编辑和文档转换。支持未安装浏览器环境。
3. **P44.3 扩展语言**。按明确消费需求选择下一项。Swift 先做静态库与 SPM 的 C 包装，核对运行时初始化和释放。Go 使用受约束的输入输出配对与显式关闭。JVM 用类型化记录和自动关闭，.NET 用受控句柄与资源释放。Dart 原生部分与 [P45](p45-client-adapters.md) 协调。每种语言单独验证目标架构、并发和打包。未验证的名称只作保留。
4. **P44.4 分发**。每个已支持的包接入 [P30](p30-sdk-distribution.md) 的版本源和许可检查。锁定产物、系统与架构，缺失库和 ABI 不符时初始化即失败。不得绕过原生支持范围调用远程转换。

## 验收标准

- Python 与 Rust 外部消费者对同一四格式样本执行查询、修改、保存重开。与核心结果对照修订、公式、文本、错误类别及未改资源。类型检查能拒绝错配结果。
- 验证空附件、多附件、64 位偏移、无效输入、预算拒绝、取消、异常退出和多会话释放。重复调用不使用悬挂内存。输出失败保留原件。
- 从干净环境仅安装候选归档完成示例。逐语言列出系统、工具链、已验证操作与未验证能力。缺少某语言的真机或运行时证据时保留该分支待验。

## 交付与验证记录

- 代码生成与原生动态库：`tools/gen-sdk/{codegen-common,emit-rust,emit-python}.mbt` 生成 `native/crates/wasmoffice-host/src/protocol.generated.rs` 与 `bindings/python/src/wasmoffice/protocol_generated.py`；`tools/build-native.mbtx`（支持 `--so-only`）产出 `libwasmoffice_native.a`（61,230,650 B）及 `-fPIC -Wl,-Bsymbolic` 链接的 `libwasmoffice_native.so`（67,467,208 B，12 项导出符号，ABI 19，`0.0.3`）。
- 绑定矩阵（Linux x86_64；工具版本见下方）：

| 语言 | 目录 | 工具链 | 状态 |
| --- | --- | --- | --- |
| Rust | `native/crates/wasmoffice-host` | `rustc 1.100.0` | 已验证（`cargo test`：host 10/10、raster 13/13、cli 1/1，含 `typed_protocol_and_importer_roundtrip`） |
| Python | `bindings/python` | `Python 3.12.16` | 已验证（独立 `.temp/p44-venv` 安装 wheel，四格式对照 Rust/Node、`mypy --strict` 正负用例、64 位区间/原子写/缺库/ABI 不符） |
| Go | `bindings/go` | `go 1.24.3` | 已验证（cgo + `runtime.Pinner`，针对 `libwasmoffice_native.so`） |
| Java | `bindings/java` | `OpenJDK 21.0.13` | 已验证（JDK 21 FFM 冒烟） |
| .NET | `bindings/dotnet` | `.NET 10.0.115` | 已验证（`SafeHandle` + `IDisposable` 冒烟） |
| Dart | `bindings/dart` | `Dart 3.14.0` | 已验证（`NativeFinalizer` + `_domain` 增量还原） |
| Swift | `bindings/swift` | 未安装 | **未验证**（Linux 环境无 Swift 工具链） |

- 集成测试：`bun test tests/integration/p44-language-bindings.test.ts` 4/4 通过（75 断言）。
- 已修复问题：`tools/gen-sdk/main.mbt` 传播 `common_renames`；`bindings/python/src/wasmoffice/errors.py` 补齐 `source-range-required`/`row-index-required` 分类；`bindings/dart/lib/src/engine.dart` 补齐 `_domain` 增量信封还原。
- 未覆盖范围：macOS/Windows/arm64 架构产物及 Swift SPM 运行时验证待对应环境补齐。
