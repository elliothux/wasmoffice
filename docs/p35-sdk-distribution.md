# P35 正式发布、托管资产与其他分发渠道

复用已验收的本地包，按渠道验证和分发同一构建。

状态为 `planned`。功能优先级 P2。依赖 [P24](implemented/p24-sdk-local-delivery.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 范围与已有决策

接续 [P24 本地交付](implemented/p24-sdk-local-delivery.md)。本阶段只承担版本化托管、额外渠道和正式发布流程。复用 P24 的九包候选、许可、依赖清单和原样消费验证。2026-12-10 确定 React 包路径和 mooncakes 的公开边界。版本策略和首次正式发布范围仍待确定。默认只做演练。

### 已登记名称（首次发布前复核）

| 平台 | 类型 | 名称 |
| --- | --- | --- |
| npm | 组织 | `wasmoffice`（`@wasmoffice/*`） |
| NuGet | 组织 | `wasmoffice` |
| Maven Central | 命名空间，已验证 | `dev.wasmoffice` |
| crates.io、PyPI、pub.dev、RubyGems、Hex | 占位包 0.0.0 | `wasmoffice` |
| Cloudflare | 域名 | `wasmoffice.dev` |

占位版本 `0.0.0` 已占用，各 registry 的首次真实版本必须高于它。

### 发布单元

| Registry | 包名 | 产物来源 |
| --- | --- | --- |
| npm | `@wasmoffice/wasm` | `packages/wasm/dist` 的四个 `<format>.wasm` 与 `engine-source` |
| npm | `@wasmoffice/web-core`、`@wasmoffice/ui` | 各自 `dist` 与 `dist/types` |
| npm | `@wasmoffice/docx`、`@wasmoffice/xlsx`、`@wasmoffice/pptx`、`@wasmoffice/pdf` | `dist` 的 `core`、`web`、`headless`、`worker` |
| npm | `@wasmoffice/react` | 四个格式 `src/react` 迁出后的编辑器组件、`mountEditor`、面板与类型，按 `dist/<format>` 分目录 |
| npm | `@wasmoffice/node` | `packages/node/dist` 的 ESM 入口与公开类型 |
| npm | `@wasmoffice/devtools` | 独立面板，可不发布 |
| mooncakes | `wasmoffice/bridge` | `modules/bridge` |
| Cloudflare | 文档站与版本化资产 | `packages/wasm/dist`、`examples/web-sdk/dist` |
| Swift 与其他语言 | 各自绑定包 | 后续按同一版本号发布 |

React 包名落在已占用的 `@wasmoffice/*` 组织内，不需要额外占名。

## 实施批次

### P35.1 发布版本与候选清单

版本源、拓扑与归档检查归 [构建脚本](../tools/build-packages.mbtx) 和发布脚本。只在候选包里移除发布限制，保留私有根工作区。按 [开发说明](references/development.md) 锁定工具链。验证许可证、NOTICE、Unicode 许可和第三方归属。只有显式选中的交付单元参与。

#### 各发布单元的编译后端

| 发布单元 | 后端 | 说明 |
| --- | --- | --- |
| npm `@wasmoffice/wasm` 与四个领域包（浏览器 Worker） | wasm-gc | 现状固定。核对原始导入与内建字符串选项，用 `builtins: ["js-string"]` 与 `importedStringConstants: "_"` 编译后没有自定义宿主函数导入 |
| npm `@wasmoffice/ui` 与 `@wasmoffice/react` | 无 MoonBit 后端 | 纯 TypeScript 与 JSX；运行时加载同一份 wasm-gc 引擎 |
| Node 与 Bun 无 DOM 路径 | 同一份 wasm-gc | 不另编 |
| Cloudflare 资产 | 同一份 wasm-gc | `engineBuildIds` 必须与 npm 一致 |
| mooncakes `wasmoffice/bridge` | 不固定 | 发布源码，后端由消费方决定。`preferred_target = "wasm-gc"`；按 P33 实际验证的目标声明 |
| P33 CLI | native（C 后端，暂定） | 按 P33 的实测目标登记 |
| Swift | native（C） | 静态库 `pkgtype(kind: "foreign_library")` 与 `#export_name`，宿主调用 `moonbit_init()` |
| crates.io、PyPI、RubyGems、Hex、NuGet、Maven | native（C）加 `extern "C"` | `extern "C"` 已实测可用 |
| pub.dev | Web 用 wasm-gc；桌面与移动用 native（C）加 `dart:ffi` | 首批建议只发 Web |
| 传统 wasm | 暂不规划 | 当前产物不可用，见 [P33](p33-native-cli.md) |
| LLVM | 待实测 | 固定工具链上被禁用 |

### P35.2 静态和远程资源

同一构建生成按格式、版本、ABI 和摘要绑定的资产清单。`staticAssets` 从宿主明确提供的目录加载。`cdnAssets` 必须显式选择版本及来源。核对引擎、Worker 与字体清单。缺失、跨版本或内容不符时在初始化前拒绝，清掉失败缓存。默认配置不向远程服务发请求。

### P35.3 mooncakes 公开边界

仅公开 `wasmoffice/bridge`。其 [moon.mod](../modules/bridge/moon.mod) 引用 core、formats 和 layout。单独改包名无法解决外部解析。先用隔离消费者核实 registry 是否能限制内部模块可见性并解析传递依赖。未证明前保留内部模块私有，单列该渠道缺口。禁止将工作区路径、复制的核心源码或本地缓存当成公开依赖方案。

历史记录中 `moon publish --dry-run` 因 `Registry login is required` 未验证。无需为本地演练变更账户或凭据。缺少真实渠道证据时只报告已验证的归档与本地消费范围。

### P35.4 发布演练与正式流程

1. 手动触发默认执行 dry-run。正式发布、推送 tag 与部署均须另获用户授权。正式流程校验版本 tag 与候选构建一致。
2. 核对候选版本、内容摘要和依赖，按 P24 重新验证同一组归档。发布准备和上传分开。仅在候选归档中移除发布限制。确认各许可与声明文件齐全。
3. 按获准渠道执行。mooncakes 单独验证 `wasmoffice/bridge`。npm 按 wasm、web-core、ui、四个领域包、node 和 react 的依赖顺序发布。devtools 可选。随后单独部署文档与版本化资产。
4. 发布后从各 registry 拉取刚发布的版本运行 P24 的原始消费工程。记录可恢复的版本及渠道撤回能力。缺少外部验证时只报告本地结果。

## 验收标准

- 本地已验收的版本可通过版本化目录加载。替换引擎、Worker 或资产摘要时检查失败。跨版本缓存不会混用。显式远程地址缺失时本地模式继续可用。
- 演练期间无外部发布、tag、部署、密钥读取或凭据变更。获准发布时逐渠道记录候选摘要、真实安装、失败阶段和恢复方法。任何未通过的渠道保留待验证状态。
