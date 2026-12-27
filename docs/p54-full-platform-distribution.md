# P54 全平台、全语言发布矩阵与命名统一

开发者可在全主流语言注册表与桌面/服务端包管理器上一次性安装同一版本、命名一致且开箱即用的 WasmOffice SDK 与 CLI。

状态为 `planned`（当前仅 npm 16 包 `0.0.4` 与 Cloudflare `wasmoffice.dev` 在线，mooncakes 停留在 `0.0.2`，其余原生与语言渠道尚未启用）。功能优先级 P2。依赖 [P30](p30-sdk-distribution.md)、[P37](implemented/p37-native-cli.md)、[P38](implemented/p38-native-raster.md)、[P44](implemented/p44-language-bindings.md)、[P45](implemented/p45-client-adapters.md)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 目标、范围与不做项

- **一次性全语言支持**：本阶段一次落地全部目标语言与渠道（JS/TS、MoonBit、C/C++、Rust、Python、Go、Java、.NET、Dart、Swift、Ruby、Elixir 及 CLI 包管理器），不按语言分批延后。
- **Web 跨框架策略**：默认完整 UI 保持 React 19 + open Shadow DOM + Tailwind CSS + Base UI 内核，不重写为 Solid、Svelte 或原生 DOM。将 `<wasmoffice-editor>` 产品化为 `@wasmoffice/web-element`，一次覆盖 Vue、Svelte、Solid、Angular 与纯 HTML，并把 `react` / `react-dom`（`^19.0.0`）列为直接依赖（或内部打包隔离），避免非 React 宿主手工安装 React。
- **原生 4 平台矩阵**：仅覆盖 `linux-x64`（glibc）、`linux-arm64`（glibc）、`darwin-arm64` 与 `windows-x64`。
- **明确不做项**：
  - 不发布官方协作服务 OCI 容器镜像；`@wasmoffice/collaboration-server` 以 SDK、CLI、文档与参考 [Dockerfile](../packages/collaboration-server/Dockerfile) 交付。
  - 不接入 Debian/Ubuntu APT、Fedora DNF、Alpine APK 官方发行版源与 Chocolatey。
  - 不纳入 `darwin-x64`、`windows-arm64`、`linux-musl` 以及 iOS / Android 移动端原生构建。
  - `@wasmoffice/devtools` 公开化归 [P53](p53-devtools-sdk.md)（本阶段 npm 发布矩阵为 17 包；若 P53 同期合并则为 18 包）。

## Day-1 命名规则（`WasmOffice` vs `wasmoffice`）

仓库内历史代码混用了 `Wasmoffice` 与 `WasmOffice`。本阶段按 Day One 一次改完，不保留旧名兼容别名或重导出；历史归档 `docs/implemented/*` 与 `docs/releases/*` 保持原样。

- **使用 `WasmOffice`**：所有语言中的 PascalCase / camelCase 标识符（如 `WasmOfficeEngine`、`WasmOfficeError`、`createDshWasmOfficePlugin`）、.NET 包名与命名空间、Swift 模块名与目标名、Ruby 与 Elixir 模块名。
- **保持全小写 `wasmoffice`**：各包管理器小写包名（`@wasmoffice/*`、PyPI / crates.io / pub.dev / RubyGems / Hex 的 `wasmoffice`、Maven `dev.wasmoffice`、mooncakes `wasmoffice/*`）、C 头文件与库名（`wasmoffice.h`、`libwasmoffice_native`）、CLI 命令名（`wasmoffice`）、目录名与蛇形文件名。

| 范围 | 当前（`Wasmoffice`） | 统一后（`WasmOffice`） |
| --- | --- | --- |
| [packages/dsh-wasmoffice](../packages/dsh-wasmoffice/src/index.ts) | `createDshWasmofficePlugin`、`DshWasmofficePluginOptions`、`DshWasmofficePluginHandle` | `createDshWasmOfficePlugin`、`DshWasmOfficePluginOptions`、`DshWasmOfficePluginHandle` |
| [bindings/python](../bindings/python/src/wasmoffice/errors.py) | `WasmofficeError`（及 `__init__.py`、测试） | `WasmOfficeError` |
| [bindings/dotnet](../bindings/dotnet/Wasmoffice.csproj) | 文件 `Wasmoffice.csproj`、`WasmofficeNative.cs`、`WasmofficeSession.cs`；命名空间与类型 `Wasmoffice*` | 重命名为 `WasmOffice.csproj`、`WasmOfficeNative.cs`、`WasmOfficeSession.cs`；`namespace WasmOffice` 及全部 `WasmOffice*` 类型（同步 `SmokeTest.csproj`、`Program.cs`、`README.md`） |
| [bindings/java](../bindings/java/README.md) | `WasmofficeEngine.java`、`WasmofficeSession.java`、`WasmofficeException.java`、`WasmofficeSmokeTest.java` | 重命名为 `WasmOffice*.java` 与类名 `WasmOffice*`（Java package 保持 `dev.wasmoffice`） |
| [bindings/dart](../bindings/dart/pubspec.yaml) 与 [flutter-host](../examples/client-adapters/flutter-host/pubspec.yaml) | `WasmofficeEngine`、`WasmofficeSession`、`WasmofficeException`、`WasmofficeFormat`、`WasmofficeNativeBackend` 等 | 全部改为 `WasmOffice*`（`package:wasmoffice/wasmoffice.dart` 与蛇形文件名保持不变） |
| [bindings/swift](../bindings/swift/Package.swift) | `Sources/Wasmoffice/Wasmoffice.swift`、`Sources/CWasmoffice/` 与对应 target | 重命名为 `Sources/WasmOffice/WasmOffice.swift`、`Sources/CWasmOffice/`，模块与类型为 `WasmOffice` / `CWasmOffice` |
| [snippets.ts](../apps/website/src/i18n/home/snippets.ts) 与 [bindings/README.md](../bindings/README.md) | `import Wasmoffice`、`using Wasmoffice;`、`dotnet add package Wasmoffice`、`Wasmoffice::Docx`、`alias Wasmoffice.Docx` | 全部改为 `WasmOffice` |
| 私有 `test-lab/` | `p39-dsh-and-http.test.ts`、`p44-language-bindings.test.ts` | 同步更新符号与文件名引用 |

*(注：后续新增的 Ruby 与 Elixir 绑定从一开始就分别使用 `WasmOffice` 模块命名。)*

## 全平台发布渠道与产物矩阵

所有公开包与产物均与根 [sdk-release.json](../sdk-release.json) 保持同一版本号与 ABI `19`；已有 `0.0.0` 占位的注册表首次真实版本必须高于 `0.0.0`。

| 渠道 | 命名 / 坐标 | 发布产物 | 后端 / 依赖形态 |
| --- | --- | --- | --- |
| **npm** | `@wasmoffice/*` | 17 包：现有 16 包 + 新增 `@wasmoffice/web-element`（若 [P53](p53-devtools-sdk.md) 合并则为 18 包） | WasmGC + 纯 TS/React 19（`>=24.0.0` Node ESM，`react ^19.0.0`） |
| **Cloudflare** | `wasmoffice.dev` | 官网、文档、示例与 `/wasmoffice/<ver>/*`（11 个 `.wasm`、4 个 Worker、字体与清单） | 与 `@wasmoffice/wasm` 同源构建并逐字节校验 |
| **mooncakes.io** | `wasmoffice/*` | 8 个公开模块：`core`、`protocol`、`layout`、`formats`、`sdk`、`bridge`、`importers`、`collaboration`（3 个补丁 fork 按需更新） | MoonBit 源码包（`preferred_target = "wasm-gc"`） |
| **GitHub Releases** | `vX.Y.Z` | 4 平台 `libwasmoffice_native`（含 [wasmoffice.h](../modules/ffi-native/include/wasmoffice.h)）、4 平台 `wasmoffice` CLI、`linux-x64/arm64` `.deb`/`.rpm`、macOS `WasmOffice.xcframework.zip`、`SHA256SUMS.txt`、provenance attestation | native C 后端，作为各语言与包管理器的单一预编译真源 |
| **Homebrew Tap** | `elliothux/homebrew-tap` | Formula `wasmoffice`（`brew install elliothux/tap/wasmoffice`） | 拉取 GitHub Releases 的 `darwin-arm64` / `linux-*` CLI 与 SHA-256（达门槛后再提 `homebrew-core`） |
| **Scoop** | `elliothux/scoop-bucket` | Manifest `wasmoffice.json` | 拉取 GitHub Releases 的 `windows-x64` CLI 与 SHA-256 |
| **Winget** | `microsoft/winget-pkgs` | 清单 PR（经 `winget-releaser` 自动提交） | 拉取 GitHub Releases 的 `windows-x64` CLI 与 SHA-256 |
| **Arch AUR（可选）** | `wasmoffice-bin` | `PKGBUILD` 与 `.SRCINFO` | 拉取 GitHub Releases 的 `linux-x64` / `linux-arm64` CLI |
| **PyPI** | `wasmoffice` | 4 平台 wheel（`manylinux_2_28_x86_64`、`manylinux_2_28_aarch64`、`macosx_13_0_arm64`、`win_amd64`，内置动态库）+ `sdist` | Python `>=3.11`，标准库 `ctypes` |
| **NuGet** | `WasmOffice` + `WasmOffice.Native.<rid>` | 主包 `WasmOffice` + 4 个平台原生包（`linux-x64`、`linux-arm64`、`osx-arm64`、`win-x64`） | `.NET 8+`，`SafeHandle` P/Invoke |
| **crates.io** | `wasmoffice`、`wasmoffice-sys`、`wasmoffice-host`、`wasmoffice-raster`、`wasmoffice-cli` | 5 个 crate（含聚合入口 `wasmoffice`） | `build.rs` 按版本与 SHA-256 下载 GitHub Release 预编译库（规避 10 MiB 限制） |
| **Go Modules** | `github.com/elliothux/wasmoffice/bindings/go` | Git tag `bindings/go/vX.Y.Z`（`pkg.go.dev` 索引） | Go `>=1.21`，cgo + `pkg-config`（`wasmoffice_native.pc`） |
| **Maven Central** | `dev.wasmoffice:wasmoffice` | 主 JAR + 4 个平台 classifier JAR（`linux-x86_64`、`linux-aarch64`、`osx-aarch64`、`windows-x86_64`）+ sources / javadoc + GPG 签名 | JDK `22+`（CI 固定 25 LTS）正式 FFM API |
| **pub.dev** | `wasmoffice` | 纯 Dart 包 + `hook/build.dart` | Dart `>=3.4.0 <4.0.0`，Native Assets 按版本与 SHA-256 下载原生库（规避 100 MiB 限制） |
| **Swift SPM** | `elliothux/wasmoffice-swift` | 轻量 SPM 仓 + Git tag，`.binaryTarget(url:, checksum:)` 指向 `WasmOffice.xcframework.zip` | `swift-tools-version: 5.9`，macOS `arm64` |
| **RubyGems** | `wasmoffice` | 4 平台 native gem（内置动态库）+ 通用源码 gem | Ruby `>=3.1`，标准库 `fiddle`（零运行时依赖） |
| **Hex.pm** | `wasmoffice` | Elixir 包（薄 C NIF + `elixir_make`） | Elixir `>=1.16` / OTP `26+`，预编译下载 GitHub Release 动态库 |

## 仓库改造批次（按依赖顺序）

### P54.1 Day-1 命名统一与单一版本源

1. 按上方命名表一次重命名并替换全部 `Wasmoffice` → `WasmOffice`（同步私有 `test-lab/` 测试引用）。
2. 新增统一版本同步与校验脚本（如 `tools/sync-versions.mbtx`）：以根 [sdk-release.json](../sdk-release.json) 为唯一真源，校验并更新 17 个 npm `package.json`（含 P53 后为 18 个）、8 个公开 `modules/*/moon.mod`、[native-bridge.mbt](../modules/ffi-native/src/native-bridge.mbt)、[wasmoffice_capi.c](../modules/ffi-native/src/capi/wasmoffice_capi.c)、[native/Cargo.toml](../native/Cargo.toml) 及全部 9 个语言绑定的清单与版本常量。

### P54.2 跨 4 平台原生底座与 CLI 制品

1. **Windows / macOS C ABI 移植性**：修改 [wasmoffice_capi.c](../modules/ffi-native/src/capi/wasmoffice_capi.c)，新增 `#ifdef _WIN32` 分支（`InitOnceExecuteOnce` + `SRWLOCK` 替代 `pthread_once` / `pthread_mutex_t`），并为导出函数增加 `__declspec(dllexport)`。
2. **原生构建脚本跨平台化**：修改 [tools/build-native.mbtx](../tools/build-native.mbtx)，按目标 OS 产出 Linux `.so`（`-Wl,-soname`）、macOS `.dylib`（`clang` + `-install_name @rpath/libwasmoffice_native.dylib`）与 Windows `.dll` / `.lib`（MSVC 或 MinGW 工具链）。
3. **Rust `build.rs` 条件链接与预编译下载**：修改 [native/crates/wasmoffice-sys/build.rs](../native/crates/wasmoffice-sys/build.rs)，按 `CARGO_CFG_TARGET_OS` 条件链接系统库（Windows 不链接 `pthread` / `dl` / `m`）；未设置 `WASMOFFICE_NATIVE_LIB_DIR` 时，按版本号与硬编码 SHA-256 从 GitHub Releases 下载并校验对应平台预编译库。
4. **CLI 与包管理器清单**：保留 `native/crates/wasmoffice-cli` 四平台二进制归档；新增 `nfpm` 配置产出 `linux-x64` / `linux-arm64` 的 `.deb` 与 `.rpm`；维护 Homebrew Formula、Scoop manifest、Winget 清单模板（及可选 AUR `PKGBUILD` 模板）。

### P54.3 `@wasmoffice/web-element` 产品化与 `mooncakes.io` 同步

1. 将 [examples/client-adapters/web-element](../examples/client-adapters/web-element/package.json) 提升为 `packages/web-element/`（`@wasmoffice/web-element`）：把离线模拟用的 `vue-adapter.ts`、`svelte-adapter.ts` 留在示例目录，将 `react` / `react-dom`（`^19.0.0`）设为直接依赖（或内部打包隔离），补齐 `HTMLElementTagNameMap` 与 Vue / Svelte / Solid 类型声明，接入 [tools/pack-sdk/main.mbt](../tools/pack-sdk/main.mbt) 与 [release.yml](../.github/workflows/release.yml)。
2. 补齐 `modules/importers/moon.mod` 与 `modules/collaboration/moon.mod` 的 `0.0.4`+ 发布对齐，并在 `release.yml` 中按拓扑顺序发布全部 8 个公开模块。

### P54.4 9 种非 JS 语言绑定一次性补齐

- **Rust**（[native/Cargo.toml](../native/Cargo.toml)）：版本从 `0.1.0` 对齐 `sdk-release.json`，补全 `license`、`description`、`repository`、`readme`，按需新增 `wasmoffice` 聚合 crate（对齐 `crates.io` 已占用的 `wasmoffice@0.0.0`）。
- **Python**（[bindings/python](../bindings/python/pyproject.toml)）：复用 `_native.py` 内置库探测逻辑，新增平台 wheel 打包脚本（嵌入 4 平台动态库并标记 `manylinux_2_28_x86_64`、`manylinux_2_28_aarch64`、`macosx_13_0_arm64`、`win_amd64`）。
- **.NET**（[bindings/dotnet](../bindings/dotnet/Wasmoffice.csproj)）：扩展无参 `WasmOfficeEngine.Load()`，优先通过 `NativeLibrary.Load("wasmoffice_native", Assembly, DllImportSearchPath.AssemblyDirectory)` 自动加载 `runtimes/<rid>/native/` 内嵌库；新增 4 个 `WasmOffice.Native.<rid>` 打包项目与 NuGet 元数据。
- **Go**（[bindings/go](../bindings/go/go.mod)）：将硬编码相对路径 `#cgo LDFLAGS` 改为 `#cgo pkg-config: wasmoffice_native` 并提供 `wasmoffice_native.pc.in`；每次发版推送 `bindings/go/vX.Y.Z` tag。
- **Java**（[bindings/java](../bindings/java/README.md)）：从 JDK 21 `--enable-preview` 迁移至 **JDK 22+ 正式 FFM API**（`getUtf8String` → `getString`、`allocateArray` → `allocateFrom`），新增默认 `WasmOfficeEngine.load()` 从 classpath JAR 资源解压并校验 SHA-256 加载原生库，补齐 Maven `pom.xml`、sources / javadoc JAR、4 个平台 classifier JAR 与 GPG 签名。
- **Dart**（[bindings/dart](../bindings/dart/pubspec.yaml)）：移除 `publish_to: none`，补全 `repository`、`homepage`、`LICENSE`，新增 `hook/build.dart`（Native Assets）按版本与 SHA-256 下载并校验 GitHub Release 动态库，更新 `engine.dart` 自动加载。
- **Swift**（[bindings/swift](../bindings/swift/Package.swift)）：在 macOS arm64 runner 上实测并修通构建，打包 `WasmOffice.xcframework.zip`（含 `module.modulemap` 与 `wasmoffice.h`），并同步更新独立轻量仓 `elliothux/wasmoffice-swift` 的 `Package.swift` 与 Git tag。
- **Ruby**（新增 `bindings/ruby`）：使用标准库 `fiddle`（零运行时依赖）封装 12 函数 C ABI，`WasmOffice` 模块提供会话生命周期、错误映射、附件与字节输出；打包 4 平台 native gem 与源码 gem。
- **Elixir**（新增 `bindings/elixir`）：编写薄 C NIF（`erl_nif.h`），所有文档调用标记 `ERL_NIF_DIRTY_CPU_BOUND` 避免阻塞 BEAM 调度器；`WasmOffice` 模块提供安全句柄资源（`enif_alloc_resource` 自动回收）与异常转换；通过 `elixir_make` 从 GitHub Releases 下载并校验 4 平台动态库。

## GitHub CI 与发布工作流调整

### 1. 基础镜像与工具链（`docker/ci.Dockerfile`、`.github/workflows/ci-image.yml`）

- 将 [docker/ci.Dockerfile](../docker/ci.Dockerfile) 的 OpenJDK 升级至 **25 LTS**，预装固定版本 Rust、Ruby、Elixir/OTP 与 `nfpm`，避免每次 CI 现场下载。
- 评估将 [ci-image.yml](../.github/workflows/ci-image.yml) 扩展为 `linux/amd64,linux/arm64`（若仅在 `ubuntu-24.04-arm` 安装 MoonBit + Rust 跑原生编译，可保持单架构基础镜像降低构建耗时）。

### 2. PR 门禁（`.github/workflows/ci.yml`）

- 顶层 `permissions` 补充 `id-token: write`；在非 fork 运行条件下，私有 `test-lab` 检出改为通过固定 SHA 的 `Infisical/secrets-action@d2e351f16c6ca20d17c85e6c992e04bdeb64e87d # v1.0.18`（`method: "oidc"`、`project-slug: ${{ vars.INFISICAL_CI_PROJECT_SLUG }}`、`identity-id: ${{ vars.INFISICAL_CI_IDENTITY_ID }}`、`env-slug: "prod"`、可选 `domain: ${{ vars.INFISICAL_DOMAIN || 'https://app.infisical.com' }}`）在运行时注入 `WASMOFFICE_GITHUB_TEST_REPO_READ_PAT`，检出步骤改读 `${{ env.WASMOFFICE_GITHUB_TEST_REPO_READ_PAT }}`。
- 在 `build-and-prepare` 中加入统一版本检查脚本、`WasmOffice` 命名残留检查与 `packages/web-element` 构建测试。
- 新增 `native-matrix` job，并行运行在 4 个 GitHub 托管 runner：
  - `ubuntu-24.04`（`linux-x64`）
  - `ubuntu-24.04-arm`（`linux-arm64`）
  - `macos-15`（`darwin-arm64`）
  - `windows-2025`（`windows-x64`）
- 每个 runner 验证：编译 `libwasmoffice_native` → 编译并测试 `wasmoffice` CLI → 跑通 Rust、Python wheel、.NET 8、Go、Java 25、Dart、Ruby、Elixir（及 macOS 上的 Swift `swift test`）。
- 将 `native-matrix` 加入 `merge-and-qualify` 必过依赖。

### 3. 全平台发布 DAG（`.github/workflows/release.yml`）

```text
validate-release (校验 tag、PR CI、全仓版本号与 ABI 一致)
  ├── publish-npm (17 包，含 @wasmoffice/web-element + provenance；P53 合并后为 18 包)
  ├── publish-mooncakes (8 个公开模块按拓扑顺序 moon publish)
  └── build-native-matrix (4 个 runner 并行编原生库 + CLI + .deb/.rpm + macOS XCFramework)
        └── publish-github-release (上传全部归档 + SHA256SUMS.txt + attestation)
              ├── publish-pypi (4 平台 wheel + sdist，OIDC)
              ├── publish-nuget (WasmOffice + 4 个 Native.<rid> 包，OIDC)
              ├── publish-crates (按依赖序发布 5 个 crate，OIDC)
              ├── publish-maven (主 JAR + 4 个 classifier JAR + GPG 签名)
              ├── publish-pubdev (dart pub publish --force，OIDC)
              ├── publish-rubygems (4 平台 native gem + 源码 gem，OIDC)
              ├── publish-hex (mix hex.publish，Workload Identity OIDC)
              ├── publish-go-swift-tags (推送 bindings/go/vX.Y.Z 与 wasmoffice-swift tag)
              └── publish-cli-managers (更新 homebrew-tap / scoop-bucket / winget-pkgs PR / 可选 AUR)
```

- 顶层 `permissions` 补充 `contents: write`、`id-token: write`、`attestations: write`。
- 所有发布 job 绑定 GitHub Environment `release`（建议开启人工审批并限制仅允许 `release` 分支与 `v*` tag）。
- 统一通过 **Infisical** 管理全部静态密钥，GitHub Secrets 不再保存长期凭据：需要静态密钥的 job（`publish-npm` 新包首版临时令牌、`publish-mooncakes`、`publish-crates` 新 crate 首版临时令牌、`publish-maven`、`publish-go-swift-tags` 与 `publish-cli-managers` 使用 `WASMOFFICE_GITHUB_DISTRIBUTION_REPOS_WRITE_PAT` 及 `WINGET_PAT`）在 `environment: release` 下通过固定 SHA 的 `Infisical/secrets-action@d2e351f16c6ca20d17c85e6c992e04bdeb64e87d # v1.0.18`（`method: "oidc"`、`project-slug: ${{ vars.INFISICAL_RELEASE_PROJECT_SLUG }}`、`identity-id: ${{ vars.INFISICAL_RELEASE_IDENTITY_ID }}`、`env-slug: "prod"`、可选 `domain: ${{ vars.INFISICAL_DOMAIN || 'https://app.infisical.com' }}`）按运行时环境变量注入；7 个支持 Trusted Publishing 的注册表（`npm`、`PyPI`、`NuGet`、`crates.io`、`pub.dev`、`RubyGems`、`Hex.pm`）直接使用 GitHub Actions OIDC。CI 与 Release 切换验证通过后，移除旧仓库级 GitHub Secrets `TEST_LAB_TOKEN` 与 `NPM_TOKEN`。
- 保留 `workflow_dispatch` 默认 `dry_run=true` 演练模式；每个渠道先查远端是否已存在 `X.Y.Z`，支持单渠道失败后幂等重跑。
- 顺带更新 [p52-collaboration-service.md](implemented/p52-collaboration-service.md) 中类似官方镜像名的 `docker run` 示例，改为“从参考 `Dockerfile` 自建”。

## 验收标准与足够检查

1. 统一版本校验脚本与命名残留扫描通过：所有公开包、模块与常量与 [sdk-release.json](../sdk-release.json) 一致，活动源码中无遗留 `Wasmoffice` 标识符。
2. `.github/workflows/ci.yml` 的 `native-matrix` 4 个平台全绿，且 `packages/web-element` 在真实 Vue / Svelte / Solid 消费工程中完成挂载与单格式加载校验。
3. `.github/workflows/release.yml` 以 `dry_run=true` 全流程通过，确认全部渠道归档、校验和、签名与元数据完整且不含私有目录引用。
4. 正式发布后，在干净目录直接从各外部注册表（npm、mooncakes、GitHub Releases、PyPI、NuGet、crates.io、Go Modules、Maven Central、pub.dev、SPM、RubyGems、Hex.pm 及 Homebrew/Scoop/Winget）安装冒烟并记录真实版本与运行链接。无外部发布证据时仅报告本地或 dry-run 结果。

## 维护者准备清单（Owner TODO）

完整的外部账号、Infisical 项目与 OIDC Machine Identity、6 渠道 OIDC Trusted Publishing 绑定、GPG 密钥生成、密钥录入与核验步骤（含 Codex Computer Use 安全守则）统一在 [全平台发布外部账号、OIDC 与 Infisical 密钥配置清单](references/release-setup-checklist.md) 维护。

当前就绪状态摘要（截至 2026-12-26）：

- **已就绪**：npm `@wasmoffice` 组织、Cloudflare `wasmoffice.dev`、mooncakes.io `wasmoffice` 账号、NuGet `wasmoffice` 组织、Maven Central `dev.wasmoffice` 已验证命名空间、PyPI / crates.io / pub.dev / RubyGems / Hex.pm 的 `wasmoffice@0.0.0` 占位包、4 个独立下游仓库（`elliothux/homebrew-tap`、`elliothux/scoop-bucket`、`elliothux/wasmoffice-swift`、`elliothux/winget-pkgs` Fork），以及 `elliothux/wasmoffice` 的 `release` GitHub Environment（审批人 `elliothux`，分支 `release` 与标签 `v*`；不可变 OIDC Subject 前缀 `repo:elliothux@23466520/wasmoffice@1408510130`）。
- **待配置**：2 个 Infisical 项目（`wasmoffice-release`、`wasmoffice-ci`）与 2 个仅允许 OIDC 的 Machine Identity（绑定不可变 Subject 前缀与 `job_workflow_ref`）、4 个必需 GitHub Actions Variables（`INFISICAL_RELEASE_PROJECT_SLUG`、`INFISICAL_RELEASE_IDENTITY_ID`、`INFISICAL_CI_PROJECT_SLUG`、`INFISICAL_CI_IDENTITY_ID`，可选 `INFISICAL_DOMAIN`）、6 渠道 OIDC 绑定（PyPI、crates.io `wasmoffice`、NuGet、RubyGems、pub.dev、Hex.pm），以及录入 Infisical 的 9 个发布密钥与 1 个 CI 密钥（可选：NuGet `WasmOffice.` 前缀保留、Arch AUR `AUR_SSH_PRIVATE_KEY`）。
- **切换与首版后收尾**：`ci.yml` / `release.yml` 切换 Infisical OIDC 并验证通过后，删除旧 GitHub 仓库级 Secrets（`TEST_LAB_TOKEN`、`NPM_TOKEN`）；4 个新建 crate 与新增 npm 包切 OIDC 后删除 Infisical 中的临时 `CARGO_REGISTRY_TOKEN` 与 `NPM_TOKEN`；向 `microsoft/winget-pkgs` 提交首版初始清单 PR。
