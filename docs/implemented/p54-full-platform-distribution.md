# P54 全平台、全语言发布矩阵与命名统一

开发者可在全主流语言注册表与桌面/服务端包管理器上一次性安装同一版本、命名一致的 WasmOffice SDK 与 CLI。

状态为 `implemented`（已随 `v0.0.5` / ABI `19` 全渠道发布，见 [docs/releases/0.0.5.md](../releases/0.0.5.md) 与 [Release SDK #52055888462](https://github.com/elliothux/wasmoffice/actions/runs/52055888462)）。功能优先级 P2。依赖 [P30](../p30-sdk-distribution.md)、[P37](p37-native-cli.md)、[P38](p38-native-raster.md)、[P44](p44-language-bindings.md)、[P45](p45-client-adapters.md)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [外部配置手册](../references/release-setup-checklist.md)

## 已交付范围

- **P54.1 Day-1 `WasmOffice` 命名统一与单一版本源**：全仓 PascalCase / camelCase 标识符、.NET 包/命名空间/文件名、Java 类/文件名、Swift 模块/目标、Ruby 与 Elixir 模块统一为 `WasmOffice`（零旧名兼容别名），包管理器包名、C 头文件/库名、CLI 与蛇形文件名保持 `wasmoffice`。新增 `tools/sync-versions.mbtx`（`--check`、`--write`、`--check-naming`）对齐根 [sdk-release.json](../../sdk-release.json)。
- **P54.2 跨 4 平台原生底座与 CLI 制品**：`modules/ffi-native` 补齐 Win32 `InitOnceExecuteOnce`/`SRWLOCK` 与导出符号，`tools/build-native.mbtx` 覆盖 `linux-x64`、`linux-arm64`、`darwin-arm64`、`windows-x64`（`.so`/`.dylib`/`.dll`/`.lib` 与 `wasmoffice_native.pc`），Windows CI 与发布统一使用 `MOON_CC="clang-cl"` 保证 `-fwrapv` 语义。新增 `nfpm` `.deb`/`.rpm`、macOS `WasmOffice.xcframework.zip` 与 Homebrew/Scoop/Winget 清单模板（及可选 AUR 模板）。
- **P54.3 `@wasmoffice/web-element` 产品化与 mooncakes 同步**：`<wasmoffice-editor>` 提升为第 17 个 npm 公开包（内置 React 19 依赖与 Vue/Svelte/Solid 类型入口）；8 个公开 `mooncakes.io` 模块（`core`、`protocol`、`importers`、`collaboration`、`layout`、`formats`、`sdk`、`bridge`）按拓扑顺序发布 `0.0.5`。
- **P54.4 9 种非 JS 语言绑定一次性补齐**：Rust（5 crate + 条件链接 + SHA-256 预编译下载）、Python（`sdist` + 4 平台 wheel）、.NET（无参 `WasmOfficeEngine.Load()` + 4 个 `WasmOffice.Native.<rid>`）、Go（`pkg-config: wasmoffice_native` + `bindings/go/v0.0.5`）、Java（JDK 22+ 正式 FFM + 4 classifier JAR + GPG 签名）、Dart（`pub.dev` + Native Assets `hook/build.dart`）、Swift（macOS arm64 `WasmOffice.xcframework.zip` + `elliothux/wasmoffice-swift`）、Ruby（零依赖 `fiddle` + 4 平台 native gem）、Elixir（`ERL_NIF_DIRTY_CPU_BOUND` C NIF + `elixir_make` 预编译下载）。
- **Infisical OIDC 与全平台发布 DAG**：`ci.yml`（4 runner `native-matrix`）与 `release.yml`（固定 `NuGet/login`、`crates-io-auth-action`、`configure-rubygems-credentials` SHA，crates 预演使用 `--workspace --no-verify`，`wasmoffice-ci` 镜像内置 `jq`、`gh 2.108.0` 与预热 MoonBit 索引）接入 Infisical OIDC；旧 GitHub 仓库级 Secret（`TEST_LAB_TOKEN`、`NPM_TOKEN`）已删除。

## `v0.0.5` 线上验证证据

- PR [#17](https://github.com/elliothux/wasmoffice/pull/17)（Full CI `52038038498` 22/22）与 PR [#18](https://github.com/elliothux/wasmoffice/pull/18)（Full CI `52046481014` 22/22），合并提交 `1e4542f4c79a158af78bdd25111b48325b3e32bb`，标签 `v0.0.5`。
- 预演 [52052740014](https://github.com/elliothux/wasmoffice/actions/runs/52052740014) **17/17** 通过；正式发布 [52055888462](https://github.com/elliothux/wasmoffice/actions/runs/52055888462) **17/17** 通过（设置 `NUGET_USER=elliothu` 后重跑 `publish-nuget` 成功）。
- 16 渠道明细与校验和见 [docs/releases/0.0.5.md](../releases/0.0.5.md)（npm 17/17、`wasmoffice.dev` SHA-256 一致、mooncakes 8/8、GitHub Release 13 资产 + `SHA256SUMS.txt`、PyPI、crates.io 5/5、NuGet 5/5 已推送、Go tag、Maven Central 6/6 HTTP 200、pub.dev、Swift SPM、RubyGems 5 平台、Hex.pm、Homebrew、Scoop、Winget PR [microsoft/winget-pkgs#518515](https://github.com/microsoft/winget-pkgs/pull/518515)）。

## 不做项与后续可选收尾

- 不发布官方协作服务 OCI 容器镜像、APT/DNF/APK 发行版源、Chocolatey、`darwin-x64`、`windows-arm64`、`linux-musl` 或移动端原生构建；`@wasmoffice/devtools` 公开化归 [P53](../p53-devtools-sdk.md)。
- 可选收尾：为 4 个新 crate 与 `@wasmoffice/web-element` 绑定 Trusted Publishing 后删除 Infisical `CARGO_REGISTRY_TOKEN` 与 `NPM_TOKEN`；在 Hex.pm `Settings → Staged publishing` 关闭开关以跳过后续 2FA 放行；按需启用 Arch AUR（`packaging/aur/PKGBUILD.tmpl`）。
