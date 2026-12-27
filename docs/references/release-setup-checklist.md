# 全平台发布外部账号、OIDC 与 Infisical 密钥配置清单

本清单是 [P54 全平台、全语言发布矩阵与命名统一](../implemented/p54-full-platform-distribution.md) 的唯一外部配置操作手册，可直接交给本机 Agent（含 Codex Computer Use）按步骤执行并核验。

项目使用 **Infisical** 统一管理全部密钥（发布密钥与 CI 私有测试仓密钥）。GitHub Actions 仅保存非敏感的 **Variables**，运行时通过 Infisical Machine Identity OIDC 短期换取密钥，不再向 GitHub Secrets 写入任何长期密钥。

## 执行守则与安全边界

- **单一密钥源**：所有 API Token、PAT、GPG 私钥、`credentials.json` 与 SSH 私钥均写入 Infisical，不得写入 GitHub Secrets。
- **禁止落盘或回显密钥**：不得将任何密钥明文写入仓库文件、Git 提交、对话回复或公开日志；不得提交 `.infisical.yaml`。
- **安全录入方式**：浏览器生成的令牌直接粘贴进 **Infisical Web UI**（默认掩码，不进 shell 历史与磁盘）；本机文件类密钥通过 Infisical CLI `NAME=@<path>` 上传，临时中转文件必须设为 `0600` 并在退出时立即删除。
- **禁止裸列密钥**：不得直接运行 `infisical secrets-manager secrets`（默认以明文表格打印密钥值）。仅在 Infisical Web UI 查看掩码状态，或使用 `--output=json --silent` 经 `jq` 只输出键名。
- **人工接管点**：遇到登录、2FA、Passkey、邮件验证码、CAPTCHA，或需要人工决策的选项（Infisical Cloud 区域或自建域名、Hex `staged publishing` 开关、是否启用 Arch AUR、是否覆盖已有密钥键名）时，立即暂停并交由维护者亲自处理，完成后再继续。
- **禁止越权与过早删密钥**：本清单仅配置外部渠道、Infisical 项目/身份/密钥与 GitHub Variables；不得执行 `git commit`、`git push` 或触发正式发版。**在 P54 完成 `.github/workflows/ci.yml` 与 `.github/workflows/release.yml` 切换并验证通过前，不要删除 GitHub 仓库级旧 Secret（`NPM_TOKEN` 与 `TEST_LAB_TOKEN`）。**

## 第 0 步：已就绪项核对与前置检查

以下资源已创建或占位完成，核对存在即可，不要重复创建：

- [x] **独立 GitHub 分发仓库**（均保持独立，不挂为 submodule）：
  - `elliothux/homebrew-tap`
  - `elliothux/scoop-bucket`
  - `elliothux/wasmoffice-swift`
  - `elliothux/winget-pkgs`（已 Fork 自 `microsoft/winget-pkgs`）
- [x] **GitHub Environment**：`elliothux/wasmoffice` 的 `release` 环境（审批人 `elliothux`，允许自审，部署来源限制为分支 `release` 与标签 `v*`）。
- [x] **GitHub Actions OIDC 不可变 Subject 前缀**（2026-12-26 核验）：`elliothux/wasmoffice` 创建于 `2026-10-07T08:51:36Z`，使用不可变格式 `repo:elliothux@23466520/wasmoffice@1408510130`。
- [x] **已有组织、命名空间与占位包**：
  - npm：`@wasmoffice` 组织（已发 17 包 `0.0.5`，OIDC 已通）
  - Cloudflare：`wasmoffice.dev`（绑定 `release` 分支自动部署）
  - mooncakes.io：`wasmoffice` 账号（已发 8 模块 `0.0.5`）
  - NuGet：`wasmoffice` 组织（`WasmOffice` + 4 `WasmOffice.Native.<rid>` 已发 `0.0.5`）
  - Maven Central：`dev.wasmoffice`（`0.0.5` 主 JAR 与 4 平台 classifier 已发布）
  - PyPI / crates.io / pub.dev / RubyGems / Hex.pm：`wasmoffice` `0.0.5` 已发布
- [x] **已清理的旧 GitHub 仓库级 Secret**：`NPM_TOKEN` 与 `TEST_LAB_TOKEN` 已在切换 Infisical OIDC 并完成 `v0.0.5` 正式发版后删除。

先在本机终端运行以下只读命令，确认 `gh` 登录、仓库 Variables 与 OIDC 前缀，以及 `infisical` CLI 版本（`>=0.45`，支持 `infisical secrets-manager`）：

```bash
gh auth status
gh variable list -R elliothux/wasmoffice
gh api repos/elliothux/wasmoffice/actions/oidc/customization/sub
infisical --version
infisical secrets-manager --help >/dev/null && echo "infisical secrets-manager OK"
```

预期：`sub_claim_prefix` 为 `repo:elliothux@23466520/wasmoffice@1408510130`。若本机尚未安装 `infisical` CLI 或版本过旧，可先通过 `brew install infisical/get-cli/infisical`（或对应系统包管理器）安装/升级；若无法安装 CLI，也可全部在 Infisical Web UI 中完成录入与核验。

---

## 第一部分：Infisical 项目、OIDC Machine Identity 与 GitHub Variables

为满足最小权限隔离并兼容 Infisical Free / 未授权自建版（内置 `Viewer` 角色作用域覆盖单个项目内的全部环境，自定义角色需付费/授权版；Free 版支持无限项目和最多 5 个身份），采用**两个独立项目 + 两个只允许 OIDC 登录的 Machine Identity**。

### 1.1 确认 Infisical 实例并登录

- [ ] 向维护者确认所使用的 Infisical 实例地址：
  - US Cloud（默认）：`https://app.infisical.com`
  - EU Cloud：`https://eu.infisical.com`
  - 自建实例：维护者提供的 HTTPS 地址
- [ ] 在浏览器打开对应实例并登录（若遇到登录、2FA 或 SSO，交由维护者处理）。
- [ ] 若后续使用 CLI 上传本地文件类密钥，在本机终端登录同一实例（不带密码参数）：

```bash
infisical login
```

### 1.2 创建两个 Secrets Management 项目

在 Infisical 组织内新建以下两个 **Secrets Management** 项目（均使用内置 `Production`，slug 为 `prod`，路径为 `/`）：

1. **`wasmoffice-release`**：存放发布用密钥（9 项必需 + 1 项可选）。
2. **`wasmoffice-ci`**：存放 PR / Full CI 私有测试仓只读密钥（1 项必需）。

- [ ] 分别打开两个项目的 **Settings → General**，复制并暂存（仅非敏感标识符）：
  - `wasmoffice-release` 的 **Project Slug** 与 **Project ID**
  - `wasmoffice-ci` 的 **Project Slug** 与 **Project ID**
- 若已登录 CLI，也可用 `infisical secrets-manager projects get` 查看名称、slug 与 ID。

### 1.3 创建发布用 Machine Identity（`wasmoffice-github-release`）

- [ ] 打开组织 **Access Control → Machine Identities → + Create**，填写：
  - Name：`wasmoffice-github-release`
  - Organization Role：**`No Access`**
- [ ] 进入该身份详情页，在 **Authentication** 下点击 **+ Add Auth Method → OIDC Auth**，逐项填写并保存：
  - OIDC Discovery URL：`https://token.actions.githubusercontent.com`
  - Issuer：`https://token.actions.githubusercontent.com`
  - Subject：`repo:elliothux@23466520/wasmoffice@1408510130:environment:release`
  - Audiences：`https://github.com/elliothux`
  - Claims：`job_workflow_ref` = `elliothux/wasmoffice/.github/workflows/release.yml@*`
  - 注意：`job_workflow_ref` 仍使用名称格式，不含数字 ID；不要留空 Subject 或 Audiences，否则任意 GitHub 仓库均可换取身份令牌。
- [ ] **移除 Universal Auth**（不可跳过）：在 **Authentication** 的 **Universal Auth** 行打开菜单 → **Remove Auth Method** → 输入 `confirm` 删除，确保该身份仅能通过 GitHub Actions OIDC 认证。
- [ ] 在 **Projects** 下点击 **+ Add to Project** → 选择 **`wasmoffice-release`** → 角色选 **`Viewer`** → 保存。
- [ ] 点击顶部 **Options → Copy Machine ID**，暂存该非敏感 ID。

### 1.4 创建 CI 用 Machine Identity（`wasmoffice-github-ci`）

- [ ] 打开组织 **Access Control → Machine Identities → + Create**，填写：
  - Name：`wasmoffice-github-ci`
  - Organization Role：**`No Access`**
- [ ] 在 **Authentication** 下点击 **+ Add Auth Method → OIDC Auth**，逐项填写并保存：
  - OIDC Discovery URL：`https://token.actions.githubusercontent.com`
  - Issuer：`https://token.actions.githubusercontent.com`
  - Subject：`repo:elliothux@23466520/wasmoffice@1408510130:*`
  - Audiences：`https://github.com/elliothux`
  - Claims：`job_workflow_ref` = `elliothux/wasmoffice/.github/workflows/ci.yml@*`
- [ ] **移除 Universal Auth**：删除默认挂载的 Universal Auth，确保仅允许 GitHub Actions OIDC 认证。
- [ ] 在 **Projects** 下点击 **+ Add to Project** → 选择 **`wasmoffice-ci`** → 角色选 **`Viewer`** → 保存。
- [ ] 点击顶部 **Options → Copy Machine ID**，暂存该非敏感 ID。

### 1.5 写入 GitHub Actions 非敏感 Variables

Machine Identity ID 与 Project Slug 均为公开标识符，不是密钥。在本机终端写入仓库级 Variables（将尖括号占位符替换为实际值）：

```bash
gh variable set INFISICAL_RELEASE_PROJECT_SLUG --body "<wasmoffice-release-slug>" -R elliothux/wasmoffice
gh variable set INFISICAL_RELEASE_IDENTITY_ID  --body "<wasmoffice-github-release-id>" -R elliothux/wasmoffice
gh variable set INFISICAL_CI_PROJECT_SLUG      --body "<wasmoffice-ci-slug>" -R elliothux/wasmoffice
gh variable set INFISICAL_CI_IDENTITY_ID       --body "<wasmoffice-github-ci-id>" -R elliothux/wasmoffice
# 仅使用 EU Cloud 或自建 Infisical 时取消注释并填入实际地址（US Cloud 留空即可）
# gh variable set INFISICAL_DOMAIN --body "https://eu.infisical.com" -R elliothux/wasmoffice
```

---

## 第二部分：6 渠道 OIDC Trusted Publishing（零长期密钥）

以下 6 个渠道直接由 GitHub Actions OIDC 换取短期发布令牌，无需在 Infisical 中存储长期 API Key。统一绑定目标如下：

- **Repository**：`elliothux/wasmoffice`
- **Workflow**：`release.yml`（仅填文件名，不要带 `.github/workflows/`）
- **Environment**：`release`

### 2.1 PyPI（`wasmoffice`）

- [ ] 打开 `https://pypi.org/manage/project/wasmoffice/settings/publishing/`。
- [ ] 在 **Add a new publisher** 下选择 **GitHub**，逐项填写：
  - PyPI Project Name：`wasmoffice`
  - Owner：`elliothux`
  - Repository name：`wasmoffice`
  - Workflow name：`release.yml`
  - Environment name：`release`
- [ ] 提交并确认页面列表中已显示该 GitHub Publisher。

### 2.2 crates.io（`wasmoffice`）

- [ ] 打开 `https://crates.io/crates/wasmoffice/settings`。
- [ ] 找到 **Trusted Publishing** 区域，选择 **GitHub**，逐项填写：
  - Repository owner：`elliothux`
  - Repository name：`wasmoffice`
  - Workflow filename：`release.yml`
  - Environment name：`release`
- [ ] 保存并确认列表出现对应条目。
- 说明：其余 4 个尚未创建的新 crate（`wasmoffice-sys`、`wasmoffice-host`、`wasmoffice-raster`、`wasmoffice-cli`）将在首版发布后再绑定（见第五部分 5.2）。

### 2.3 NuGet（`wasmoffice` 组织）

- [ ] 打开 `https://www.nuget.org/account/trustedpublishing`（或登录 nuget.org → 右上角用户名 → **Trusted Publishing**）。
- [ ] 新建 **GitHub Actions** 策略，逐项填写：
  - Package Owner：`wasmoffice`（组织）
  - Repository Owner：`elliothux`
  - Repository：`wasmoffice`
  - Workflow File：`release.yml`
  - Environment：`release`
- [ ] 保存并确认策略状态为启用。

### 2.4 RubyGems（`wasmoffice`）

- [ ] 打开 `https://rubygems.org/gems/wasmoffice/trusted_publishers`（或打开 `wasmoffice` 包页 → 侧栏 **Trusted Publishers**）。
- [ ] 新增 GitHub Trusted Publisher，逐项填写：
  - Repository Owner：`elliothux`
  - Repository Name：`wasmoffice`
  - Workflow Filename：`release.yml`
  - Environment：`release`
- [ ] 保存并确认列表中可见该条目。

### 2.5 pub.dev（`wasmoffice`）

- [ ] 打开 `https://pub.dev/packages/wasmoffice/admin`。
- [ ] 勾选 **Enable publishing from GitHub Actions**，逐项填写：
  - Repository：`elliothux/wasmoffice`
  - Tag pattern：`v{{version}}`
  - 若页面显示 Environment 字段，填写：`release`
- [ ] 点击 **Save** 并确认页面保留已勾选状态。

### 2.6 Hex.pm（`wasmoffice`）

- [ ] 打开 `https://hex.pm/packages/wasmoffice`（或 Dashboard → `wasmoffice` → **Workload Identities**）。
- [ ] 新增 GitHub Actions Workload Identity（`wasmoffice@0.0.0` 占位包已存在，可直接绑定），逐项填写：
  - Audience：`hexpm`
  - Repository：`elliothux/wasmoffice`
  - Workflow：`release.yml`
  - Environment：`release`
- [ ] 若页面提示 **staged publishing**（开启后 CI 发布需人工通过 2FA 放行），暂停并询问维护者是否开启。
- [ ] 保存并确认列表中出现对应条目。

---

## 第三部分：写入 Infisical 的全部密钥（Release + CI）

- 浏览器生成的令牌请**直接粘贴到 Infisical Web UI** 对应项目的 `Production (prod)` 环境根路径 `/`，避免明文出现在命令行或 shell 历史。
- 本机文件类密钥使用 Infisical CLI `NAME=@<path>` 上传；命令执行前先在当前终端设置非敏感环境变量：

```bash
export INFISICAL_RELEASE_PROJECT_ID="<wasmoffice-release 的 Project ID>"
```

- 提示：`infisical secrets-manager secrets create` 不会覆盖已存在的同名键。若某个键已存在且维护者已确认替换，将命令中的 `create` 改为 `update`。若使用 EU Cloud 或自建实例，确认已通过 `infisical login` 选定实例或设置 `INFISICAL_DOMAIN`。

### 3.1 Maven Central GPG 密钥（`wasmoffice-release` / `prod`：`MAVEN_GPG_PRIVATE_KEY` + `MAVEN_GPG_PASSPHRASE`）

- [ ] 在本机检查是否已有可用的签名私钥：

```bash
gpg --list-secret-keys --keyid-format=long
```

- [ ] 若无适用密钥，执行 `gpg --full-generate-key` 生成（RSA 4096 或 Ed25519，记录邮箱、口令与返回的 `KEY_ID`）。
- [ ] 将公钥上传到两个密钥服务器并回查验证：

```bash
KEY_ID="<替换为你的长格式 KEY_ID>"
gpg --keyserver hkps://keys.openpgp.org --send-keys "$KEY_ID"
gpg --keyserver hkps://keyserver.ubuntu.com --send-keys "$KEY_ID"
gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys "$KEY_ID"
```

- [ ] 使用权限为 `0600` 的临时文件完成 Base64 编码并通过 `NAME=@path` 上传至 Infisical（脚本退出时自动删除临时文件，不打印私钥原文；命令兼容 macOS 与 Linux）：

```bash
(
  set -euo pipefail
  TMP_KEY="$(mktemp)"
  trap 'rm -f "$TMP_KEY"' EXIT
  chmod 600 "$TMP_KEY"
  gpg --armor --export-secret-keys "$KEY_ID" | base64 | tr -d '\n' > "$TMP_KEY"
  infisical secrets-manager secrets create \
    --projectId="$INFISICAL_RELEASE_PROJECT_ID" \
    --env=prod \
    "MAVEN_GPG_PRIVATE_KEY=@${TMP_KEY}"
)
```

- [ ] 打开 Infisical **`wasmoffice-release` → `Production (prod)` → `/`**，新增键 `MAVEN_GPG_PASSPHRASE` 并填入私钥口令。

### 3.2 Maven Central User Token（`wasmoffice-release` / `prod`：`MAVEN_CENTRAL_USERNAME` + `MAVEN_CENTRAL_PASSWORD`）

- [ ] 打开 `https://central.sonatype.com/publishing/namespaces`，确认 `dev.wasmoffice` 状态为 **Verified**。
- [ ] 打开 `https://central.sonatype.com/account` → 右上角头像 → **View User Tokens** → **Generate User Token**。
- [ ] 注意：token password 仅显示一次。直接在 Infisical **`wasmoffice-release` → `Production (prod)` → `/`** 新增以下两个键并粘贴对应值：
  - `MAVEN_CENTRAL_USERNAME`
  - `MAVEN_CENTRAL_PASSWORD`

### 3.3 mooncakes.io 凭据（`wasmoffice-release` / `prod`：`MOONCAKES_CREDENTIALS_JSON`）

- [ ] 在本机确认 MoonBit 登录状态：

```bash
moon whoami
```

预期输出 `Logged in as wasmoffice`。若未登录或已过期，暂停并让维护者执行 `moon login`。
- [ ] 通过文件引用直接上传至 Infisical（不要打印文件内容）：

```bash
infisical secrets-manager secrets create \
  --projectId="$INFISICAL_RELEASE_PROJECT_ID" \
  --env=prod \
  "MOONCAKES_CREDENTIALS_JSON=@${HOME}/.moon/credentials.json"
```

### 3.4 下游分发仓 Fine-grained PAT（`wasmoffice-release` / `prod`：`WASMOFFICE_GITHUB_DISTRIBUTION_REPOS_WRITE_PAT`）

- [ ] 打开 `https://github.com/settings/personal-access-tokens/new`。
- [ ] 逐项配置：
  - Token name：`wasmoffice-release-repos`
  - Resource owner：`elliothux`
  - Expiration：选择有效期（建议 90 天或 1 年，到期前轮换）
  - Repository access：**Only select repositories**，仅勾选：
    - `elliothux/homebrew-tap`
    - `elliothux/scoop-bucket`
    - `elliothux/wasmoffice-swift`
  - Repository permissions：**Contents** 设为 `Read and write`（`Metadata` 自动为 `Read-only`）
- [ ] 生成后直接粘贴到 Infisical **`wasmoffice-release` → `Production (prod)` → `/`**，键名 `WASMOFFICE_GITHUB_DISTRIBUTION_REPOS_WRITE_PAT`。

### 3.5 Winget Classic PAT（`wasmoffice-release` / `prod`：`WINGET_PAT`）

- [ ] 打开 `https://github.com/settings/tokens/new`（必须是 **Classic PAT**，`winget-releaser` 暂不支持 Fine-grained PAT）。
- [ ] 逐项配置：
  - Note：`wasmoffice-winget-releaser`
  - Scopes：勾选 **`public_repo`** 与 **`workflow`**（用于自动同步 `microsoft/winget-pkgs` fork）
- [ ] 生成后直接粘贴到 Infisical **`wasmoffice-release` → `Production (prod)` → `/`**，键名 `WINGET_PAT`。

### 3.6 crates.io 首版临时 Token（`wasmoffice-release` / `prod`：`CARGO_REGISTRY_TOKEN`）

- [ ] 打开 `https://crates.io/settings/tokens/new`。
- [ ] 逐项配置：
  - Name：`wasmoffice-first-publish`
  - Expiration：`30 days`
  - Scopes：勾选 **`publish-new`** 与 **`publish-update`**
- [ ] 生成后直接粘贴到 Infisical **`wasmoffice-release` → `Production (prod)` → `/`**，键名 `CARGO_REGISTRY_TOKEN`。
- 说明：该令牌仅用于首次创建 4 个未占位的 crate；首版发布并切到 OIDC 后应立即删除（见第五部分 5.2）。

### 3.7 npm 首版新包临时 Token（`wasmoffice-release` / `prod`：`NPM_TOKEN`）

- [ ] GitHub 仓库级已存在旧 `NPM_TOKEN`（2026-12-21 创建）。请维护者确认是否直接迁移现值，或打开 `https://www.npmjs.com/settings/elliothux/tokens/granular-access-tokens/new` 生成新的 30 天 granular access token（仅限 `@wasmoffice` 发布权限，用于首版创建 `@wasmoffice/web-element` 及 P53 `@wasmoffice/devtools`）。
- [ ] 将确认后的值直接粘贴到 Infisical **`wasmoffice-release` → `Production (prod)` → `/`**，键名 `NPM_TOKEN`。
- **注意**：当前线上 `release.yml` 仍读取旧 GitHub Secret，本步骤完成后**不要删除** GitHub 仓库级 `NPM_TOKEN`。

### 3.8 私有测试仓 Token（`wasmoffice-ci` / `prod`：`WASMOFFICE_GITHUB_TEST_REPO_READ_PAT`）

- [ ] 确认维护者是否保留现有 PAT 或新建 Fine-grained PAT（仅限仓库 `elliothux/wasmoffice-test`，权限 `Contents: Read-only`、`Metadata: Read-only`，建议 90 天或 1 年到期前轮换）。
- [ ] 将值直接粘贴到 Infisical **`wasmoffice-ci` → `Production (prod)` → `/`**，键名 `WASMOFFICE_GITHUB_TEST_REPO_READ_PAT`。
- **注意**：当前线上 `ci.yml` 仍读取旧 GitHub Secret，本步骤完成后**不要删除** GitHub 仓库级 `TEST_LAB_TOKEN`。

---

## 第四部分：可选配置（执行前先向维护者确认）

### 4.1 NuGet `WasmOffice.*` 前缀保留

- [ ] 打开 `https://www.nuget.org` → `wasmoffice` 组织设置 → 提交 ID 前缀保留申请 **`WasmOffice.`**（覆盖主包 `WasmOffice` 与 4 个 `WasmOffice.Native.<rid>` 包）。该项需人工审核，不阻塞首版发布。

### 4.2 Arch AUR（`wasmoffice-bin`）

- [ ] 确认维护者需要发布 Arch AUR 后，打开 `https://aur.archlinux.org/register` 完成注册。
- [ ] 本机生成专用部署密钥并将公钥贴入 `https://aur.archlinux.org/account/`：

```bash
ssh-keygen -t ed25519 -f ~/.ssh/wasmoffice_aur -C "wasmoffice-aur-ci" -N ""
```

- [ ] 通过文件引用将私钥上传至 Infisical **`wasmoffice-release` / `prod`**（不要输出私钥原文）：

```bash
infisical secrets-manager secrets create \
  --projectId="$INFISICAL_RELEASE_PROJECT_ID" \
  --env=prod \
  "AUR_SSH_PRIVATE_KEY=@${HOME}/.ssh/wasmoffice_aur"
```

---

## 第五部分：后续收尾动作（工作流切换与首版发布后执行，本次暂不执行）

以下事项依赖 P54 工作流改造完成或首版产物生成后再执行：

- [x] **5.1 清理旧 GitHub Secrets**：已于 `v0.0.5` 全平台发布及 Infisical OIDC CI 验证通过后删除旧仓库级 Secret（`TEST_LAB_TOKEN`、`NPM_TOKEN`），`gh secret list` 已清零。

- [ ] **5.2 crates.io 切全 OIDC**：首版发布后，为新建的 `wasmoffice-sys`、`wasmoffice-host`、`wasmoffice-raster`、`wasmoffice-cli` 逐一绑定 Trusted Publishing（参数同 2.2），随后在 Infisical `wasmoffice-release`（`prod`）中删除 `CARGO_REGISTRY_TOKEN` 并吊销 crates.io 上对应令牌。
- [ ] **5.3 npm 新包切 OIDC**：首版发布后，为新建的 `@wasmoffice/web-element`（及 P53 合并后的 `@wasmoffice/devtools`）在包页面绑定 Trusted Publisher，随后在 Infisical `wasmoffice-release`（`prod`）中删除 `NPM_TOKEN` 并吊销 npm 上对应令牌。
- [x] **5.4 Winget 初始 PR**：已自动提交 [microsoft/winget-pkgs#518515](https://github.com/microsoft/winget-pkgs/pull/518515)。
- [ ] **5.5 NuGet 与 Hex.pm 备忘**：GitHub 仓库变量 `NUGET_USER` 已设为个人策略创建者用户名 `elliothu`（`release.yml` 回退默认值已同步）；如需 Hex.pm 后续 OIDC 发布跳过人工 2FA 放行，可在 `https://hex.pm/packages/wasmoffice` → **Settings → Staged publishing** 关闭该开关。

---

## 第六部分：最终核验清单（执行完毕后必跑）

### 6.1 核验 GitHub Actions Variables

```bash
gh variable list -R elliothux/wasmoffice
```

确认包含以下 **4 个必需 Variable**（以及按需配置的 `INFISICAL_DOMAIN`）：

- [ ] `INFISICAL_RELEASE_PROJECT_SLUG`
- [ ] `INFISICAL_RELEASE_IDENTITY_ID`
- [ ] `INFISICAL_CI_PROJECT_SLUG`
- [ ] `INFISICAL_CI_IDENTITY_ID`
- [ ] `INFISICAL_DOMAIN`（仅 EU Cloud 或自建 Infisical 时配置）

### 6.2 仅核验 Infisical 键名（严禁打印值）

**警告**：不要直接运行 `infisical secrets-manager secrets`，它会以明文表格输出密钥值。请优先在 Infisical Web UI 目视确认键名（值默认掩码），或通过以下管道只提取键名：

```bash
export INFISICAL_RELEASE_PROJECT_ID="<wasmoffice-release 的 Project ID>"
export INFISICAL_CI_PROJECT_ID="<wasmoffice-ci 的 Project ID>"

echo "=== wasmoffice-release (prod) keys ==="
infisical secrets-manager secrets --projectId="$INFISICAL_RELEASE_PROJECT_ID" --env=prod --output=json --silent \
  | jq -r 'if type == "array" then .[] | (.secretKey // .key // .secret_key // empty) elif type == "object" then keys[] else empty end' \
  | sort

echo "=== wasmoffice-ci (prod) keys ==="
infisical secrets-manager secrets --projectId="$INFISICAL_CI_PROJECT_ID" --env=prod --output=json --silent \
  | jq -r 'if type == "array" then .[] | (.secretKey // .key // .secret_key // empty) elif type == "object" then keys[] else empty end' \
  | sort
```

逐项确认以下键名已就绪：

**`wasmoffice-release`（`prod` / `/`）— 9 个必需 + 1 个可选：**

- [ ] `MAVEN_CENTRAL_USERNAME`
- [ ] `MAVEN_CENTRAL_PASSWORD`
- [ ] `MAVEN_GPG_PRIVATE_KEY`
- [ ] `MAVEN_GPG_PASSPHRASE`
- [ ] `MOONCAKES_CREDENTIALS_JSON`
- [ ] `WASMOFFICE_GITHUB_DISTRIBUTION_REPOS_WRITE_PAT`
- [ ] `WINGET_PAT`
- [ ] `CARGO_REGISTRY_TOKEN`
- [ ] `NPM_TOKEN`
- [ ] `AUR_SSH_PRIVATE_KEY`（仅当启用 Arch AUR 时写入）

**`wasmoffice-ci`（`prod` / `/`）— 1 个必需：**

- [ ] `WASMOFFICE_GITHUB_TEST_REPO_READ_PAT`

完成后，请向维护者汇报：
1. 第一部分 2 个 Infisical 项目、2 个 OIDC Machine Identity（确认已移除 Universal Auth 并绑定不可变 Subject 前缀与 `job_workflow_ref`）及 GitHub Variables 列表；
2. 第二部分 6 个 OIDC 渠道页面的绑定结果；
3. 第三部分 Infisical 两个项目已写入的密钥名称清单（绝不包含任何值），以及确认未删除旧 GitHub Secrets；
4. 第四部分可选项及因登录、2FA 或人工决策而暂缓的项目。
