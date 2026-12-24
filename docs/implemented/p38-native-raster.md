# P38 Rust 宿主与原生绘制

同一场景在首个原生宿主中输出图像。

状态为 `implemented`（工作树已验证，未发布 crates.io 或独立二进制）。功能优先级 P2。依赖 [P27](p27-headless-rendering.md)、[P37](p37-native-cli.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 实现与产物

- **Cargo workspace**：`native/Cargo.toml`（`edition = "2021"`）包含 4 个 crate：
  - `wasmoffice-sys`：绑定 `wasmoffice.h` 的 12 个 C 函数并静态链接 `libwasmoffice_native.a`。
  - `wasmoffice-host`：封装 `Engine`、`Session`、字体目录、64 位区间读取、原子写回、事务日志、取消令牌与 R2.4 domain-delta 状态回填（`SessionInner::hydrate_domains`）。`viewportXlsx` 请求显式传 `"reveal": false`，并在轮廓缺失回拉时交替使用宽度 `91`/`92` 以绕过同参数缓存。
  - `wasmoffice-raster`：独立于 `wasmoffice-sys`，依赖 `tiny-skia 0.12.0`（BSD-3-Clause）实现严格 ODC2 解码器（magic `0x3243444f`，header 28B，node 56B，stack 128，layers 8）、全部 **25/25 项操作码**（`0..13, 15..25`）、直通 RGBA/PNG 输出、工作集预算追踪与脏区 `SceneCache`。
  - `wasmoffice-cli`：`render` 子命令接入 `wasmoffice-raster`，支持 `--page`/`--sheet`/`--range`/`--slide`、`--scale`、`--format png|rgba`、`--background`、`--tile-size`、`--max-edge-limit`、`--max-pixels`、`--max-working-set` 与 `--strict-fonts`。
- **操作码一致性**：`modules/layout/scene-opcodes.json` 为单一来源，`bun run check:scene-opcodes` 核对 MoonBit、TS 与 Rust 三端一致。
- **分块渲染一致性**：`native/crates/wasmoffice-raster/src/executor.rs` 使用平移不变的 `(v + 0.5).floor()` 取整与 8 像素内部过扫描边距（`TILE_GUTTER = 8`，计入工作集预算估算），消除 `tiny-skia` 边缘裁剪导致的抗锯齿接缝，全图与 `--tile-size 64` 输出实现 `maxChannelDiff == 0`。
- **Node 侧同步修复**：`packages/node/src/worker-raster.ts` 在 `resolveMissingOutlines` 的 XLSX 回拉中交替使用宽度 `91`/`92`，避免 `grid.mbt` 缓存导致缺失粗体字形轮廓。

## 已验证结果

- `cargo test --manifest-path native/Cargo.toml`：`wasmoffice-host` **7/7 通过**，`wasmoffice-raster` **8/8 通过**；`cargo build --release --manifest-path native/Cargo.toml` 零警告通过。
- `test-lab/` 集成测试：`bun test tests/integration/p38-native-raster.test.ts` **3/3 通过**：
  - 独立无 DOM Rust 消费工程（`p38-external-consumer`）完成打开 DOCX、原子批次 `replaceMatches`（`dryRun: false`、`committed == true`）、渲染 PNG、保存并重开验证 `ExternalRustOK`。
  - 四格式 PNG 与直通 RGBA 逐像素完全一致，且与 P27 Node CPU 满足阈值。
  - 负向控制验证 `--tile-size 64` 零差异、`max-edge-limit`/`max-pixels`/`max-working-set` 超限拒绝、`--strict-fonts` 缺字体拒绝、无效裁剪区拒绝与源文件字节不变。
- Chromium 三方像素对比：`WASMOFFICE_PW_SHARD_MODE=1 bunx playwright test tests/browser/p38-native-raster-parity.spec.ts --reporter=list` **1/1 通过**（`3.3s`）：

| 样本 | 尺寸 / 比例 | 前景像素 (Cr / CLI / Node) | Chromium vs CLI MAE (失配率) | Chromium vs Node MAE (失配率) | CLI vs Node MAE (失配率) |
| --- | --- | --- | --- | --- | --- |
| `docx-cjk-latin` | `320×200` @ `1` | `1591 / 1514 / 1551` | `1.3053` (`2.2437%`) | `1.2719` (`2.1797%`) | `0.1278` (`0.4891%`) |
| `xlsx-merged-styled` | `162×70` @ `1` | `11198 / 11201 / 11214` | `5.2060` (`16.8342%`) | `5.7662` (`16.6138%`) | `1.0090` (`2.7160%`) |
| `pptx-cropped-transparent` | `480×270` @ `0.5` | `14000 / 14000 / 14000` | `0.1338` (`0.2307%`) | `0.1338` (`0.2276%`) | `0.0146` (`0.0586%`) |
| `pdf-gradient-smask` | `240×160` @ `1` | `26624 / 26624 / 26624` | `0.1803` (`0.4219%`) | `0.1625` (`0.3333%`) | `0.0487` (`0.2005%`) |

## 已知边界

- 依赖清单与许可记录在[依赖文档](../references/dependencies.md#原生-rust-宿主与绘制依赖)。
- `xlsx-merged-styled` 中 Chromium 与两套 CPU 栅格器之间的 MAE 约 `5.2–5.8`（CLI 与 Node 之间仅 `1.009`），来源于网格线与抗锯齿对齐差异。
- 桌面界面与多平台打包归 [P45](../p45-client-adapters.md)。
