# P37 原生字节接口与 CLI

无浏览器批量检查、提取、编辑和转换。

状态为 `implemented`（工作树已验证，未发布 npm 或独立二进制）。功能优先级 P2。依赖 [R2](r2-architecture-and-performance.md)、[P21](p21-typed-command-protocol.md)、[P34](p34-atomic-batches-and-plugins.md)、[P26](p26-unified-document-api.md)、[P28](p28-structured-extraction.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 实现与产物

- **原生 C 后端**：`modules/ffi-native/src/native-bridge.mbt` 支持四格式与 `Inspect` 五类上下文，`native_sdk_version()` 返回 `0.0.2`。`modules/ffi-native/src/capi/`（`capi.mbt`、`wasmoffice_capi.c`）通过 `#export_name` 与全局 `pthread_mutex_t` / `pthread_once` 导出 12 个线程安全 C ABI 函数，按 1 字节前缀区分 `ok`/`invalid-utf8`/`closed`/`not-found`。
- **公开 C 头文件**：[wasmoffice.h](../../modules/ffi-native/include/wasmoffice.h) 定义指针/长度、UTF-8、`malloc`/`wasmoffice_bytes_free`、`wasmoffice_last_error` 借用寿命与 `WASMOFFICE_INPUT_BYTE_BUDGET`（256 MiB），在 `gcc -std=c11 -Wall -Wextra -Werror` 下零警告编译。
- **构建入口**：`bun run build:native`（`tools/build-native.mbtx`）产出 `modules/ffi-native/_build/native/release/libwasmoffice_native.a`（约 56 MiB）。WasmGC 暂存页、附件槽与 ABI 19 保持不变。
- **Rust CLI**：`native/crates/wasmoffice-cli` 复用 `wasmoffice-host` 与 `wasmoffice-raster`，提供 `version`、`inspect`、`extract`、`exec`、`convert`、`render` 子命令。标准输出仅输出约定 JSON/数据，诊断输出到标准错误。统一退出码 `0/2/3/4/5/6/7` 见[开发文档](../references/development.md#原生-c-接口rust-宿主与-cli)。
- **错误归类**：`native/crates/wasmoffice-host/src/error.rs` 将 `malformed*`、`conversion-failed` 映射为退出码 `3`（`INPUT`），`*-password-required` / `*-wrong-password` / `*-encrypted` / `protected*` 映射为 `4`（`PROTECTION`），`forbidden-operation` 映射为 `2`（`USAGE`）。

## 已验证行为与范围

- `modules/ffi-native`：`moon check --target native --deny-warn && moon test --target native` 通过（`303/303`）。
- C11 最小消费程序与 CLI 集成测试（`test-lab/`）：`bun test tests/integration/p37-native-cli.test.ts` **6/6 通过**（`154` 断言，`5.30s`），覆盖：
  - `gcc -std=c11 -Wall -Wextra -Werror` 编译并运行 `tests/native/c_consumer.c`，通过 `init-and-version`、`zero-len-and-error-slot`、`over-budget`、`lifecycle-50x`、`threaded-font-isolation`、`offset-64bit-inspect`、`aborted-temp-write`。
  - `version` 报告 ABI `19`、SDK `0.0.2`、`native-c` 与 `tiny-skia`。
  - 四格式 `inspect` / `extract`、损坏文件退出码 `3` 与 AES-128 加密 PDF 退出码 `4`。
  - `exec` 的 `--dry-run`、原子批次、禁用操作拒绝、事务日志与 `--replay-journal` 校验及篡改拒绝。
  - `convert` 全部 12 组支持组合（DOCX→PDF/HTML/MD、XLSX→PDF/CSV、PPTX→PDF、PDF→DOCX/XLSX/PPTX/TXT、MD/HTML→DOCX），不支持组合与同路径/符号链接/硬链接别名退出码 `2`，默认拒绝覆盖与 `--force`，以及混合成功/失败批处理。
  - 与 `@wasmoffice/node` 在同套随包字体下交叉核对文本、公式计算、幻灯片数与 PDF 提取文本。
- WasmGC 回归与打包：
  - `bun run check:scene-opcodes && bun run build && bun run check && bun run pack:sdk` 通过（10 份归档 `v0.0.2`, ABI `19`）。
  - `test-lab/` `bun run test:p16-core` 通过（Node 探针 `5/5`、MoonRun `4/4`）。

## 已知边界

- 当前原生构建仅在 Linux x64 环境使用 `gcc 13.3.0` 与 `rustc 1.100.0` 验证；LLVM 后端仍保持禁用，传统 wasm 未启用。
- `libwasmoffice_native.a` 与 `native/target/release/wasmoffice` 未发布为独立安装包或 CI 制品。
