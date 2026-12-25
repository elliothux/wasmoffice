# P41 PDF 验签与增量签署

查看签名覆盖范围，通过宿主签名器另存签署副本。

状态为 `implemented`（工作树已验证，未发布）。功能优先级 P2。依赖 [P18](implemented/p18-pdf-rendering-editing-and-conversion.md)、[P21](implemented/p21-typed-command-protocol.md)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与保护范围

[整文件读取](../modules/formats/src/pdf/input-read.mbt)和[区间编辑](../modules/formats/src/pdf/input-range-edit.mbt)已有签名保护。保留[现有 PDF 合同](references/formats/pdf.md)。区分可视签名标记、空签名域、已有数字签名和签署后追加的内容。首批仅对能够完整验证的未加密输入追加签名。继续保护不支持的结构。

### 实现归属

核心复用 [PDF 区间输出](../modules/formats/src/pdf/input-range-save.mbt)，签名候选与普通保存分开。Worker 负责有界字节读取、宿主回调与取消。密钥及信任库留在外部验证器。Web 面板只接收状态和公开证书摘要。

## 实施批次

1. **P41.1 只读检查**。MoonBit 遍历表单域和签名引用，解析签名值、覆盖区间、对应修订末端和修改权限。限制递归、对象数和读取量。核对区间有序、无重叠、在文件内，排除区域与签名占位匹配。记录未覆盖的后续版本。无法判定时显示原因。
2. **P41.2 宿主验签**。核心按原始字节范围提供摘要输入。宿主通过已维护的验证库检查签名及证书链，分别返回字节完整性、身份信任、时间和可用的吊销状态。缺证书或离线时显示未知。面板按签名列出覆盖版本，可用键盘定位字段。
3. **P41.3 增量另存**。冻结源身份和修订，检查权限及未保存编辑。先要求把尚未落盘的修改另存为已验证基线。追加必要的字段、签名字典、交叉引用与尾记录，预留定长内容并确定最终区间。仅向宿主签名器提供必要材料。私钥留在宿主或 KMS。
4. **P41.4 提交与取消**。收到匹配请求的结果后检查容量、源身份与修订。在候选输出回填并重新验证，再交给保存目标。取消、超时、签名过长、版本变化或验证失败均丢弃候选。禁止原地改源、自动重签或在日志中持久化凭据。

## 验收标准

- 准备未签名、可视标记、空域、有效签名、签后追加、内容损坏、越界区间和未知信任链样本。对照独立签名工具逐项核对覆盖与信任状态。缺验证器不能标为有效。
- 用本地测试签名器完成一次签署。输出前缀与源文件逐字节相同。独立工具验证签名，qpdf 检查结构，Poppler 检查页数及正文。重开后原保护仍生效。
- 对已有禁止修改的签名、加密输入、取消、过大响应和断流进行拒绝检查。源文件、当前会话与确认保存点保持不变。扩展 `p15-3-pdf-range.spec.ts` 与 `p13-field-lifecycle.spec.ts`。

## 交付与验证记录

- 实现模块：`modules/formats/src/pdf/{input-signatures,input-signatures-helpers,input-sign-incremental}.mbt`、`modules/protocol/src/pdf/{types-p41,operations-p41}.mbt`、`modules/bridge/src/pdf/pdf-p41.mbt`；TS 层位于 `packages/web-core/src/pdf-signatures.ts`、`packages/pdf/src/web/ocr-signatures.ts`、`packages/node/src/pdf-signatures.ts` 及 `packages/react/src/pdf/pdf-signatures.tsx`。
- 公开操作（5 项）：`inspectPdfSignatures`、`extractPdfSignatureMaterial`、`preparePdfIncrementalSign`、`commitPdfIncrementalSign`、`cancelPdfIncrementalSign`。
- 验证结果（工具：`OpenSSL 3.0.13`、`poppler 24.02.0`、`qpdf 11.9.0`、`Chromium 153.0.8010.12`）：
  - MoonBit 单测：`wasmoffice/formats/pdf` 43/43 通过；经典 xref 与 xref-stream 签署输出通过 `qpdf --check`。
  - 集成测试：`test-lab/tests/integration/p41-pdf-signatures.test.ts` 4/4 通过（93 断言），覆盖 8 类样本、缺验证器 `unknown`、真实增量签署逐字节前缀一致、`pdfsig`/`openssl cms -verify` 交叉核对及 `/DocMDP /P 1`、加密、取消、超限、断流拒绝。
  - 浏览器 E2E：`p41-pdf-signatures.spec.ts` 3/3、`p15-3-pdf-range.spec.ts` 5/5、`p13-field-lifecycle.spec.ts` 2/2 通过。
- 已修复问题：`modules/formats/src/pdf/input-signatures.mbt` 新增 `with_signature_read`，为区间源 PDF 挂载对象加载器且避免在 `read_source` 外层重复包裹 `pdf_bound`（防止 `source-range-required` 被覆盖为 `limit-exceeded`）。
- Wasm 体积：`pdf.wasm` 8,988,653 B（8.57 MiB，0 自定义宿主导入）。
- 未覆盖范围：仅使用本地 `openssl` 测试 CA/证书，未对接外部 KMS/HSM 或在线 OCSP/CRL 吊销服务。
