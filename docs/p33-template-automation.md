# P33 跨格式模板与批量生成

ERP 和自动化任务从一份模板批量生成合同、报表、演示稿与表单副本。

状态为 `planned`。功能优先级 P2。依赖 [P22](implemented/p22-node-sdk.md)、[P26](implemented/p26-unified-document-api.md)、[P28](implemented/p28-structured-extraction.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 调用合同（拟议）

[Docx.fillTemplate](../packages/node/src/docx.ts) 已支持字符串替换。[核心实现](../modules/formats/src/docx/search-replace.mbt) 校验键、值与重复占位符，一次提交并记录历史。保留 `await doc.fillTemplate({ name: "Ada" })`、现有返回值与 256 项限制。扩展模板显式编译，复用匹配、原生对象写入和保真保存。不能把已有普通文档中的花括号自动解释成控制语句。

```ts
import { compileTemplate } from "@wasmoffice/node";

const template = await compileTemplate(input, { missing: "error", signal });
try {
  const fields = template.schema;
  const data = { customer: "Ada", paid: true, lines: [{ item: "Pen", qty: 2 }] };
  const result = await template.generate(data, { images: { logo: png }, signal });
  await persistCopy(result.bytes, result.diagnostics);
  for await (const item of template.generateMany(records, { concurrency: 2, signal })) {
    if (item.ok) await writeCopy(item.index, item.bytes);
    else await reportFailure(item.index, item.error);
  }
} finally {
  await template.close();
}
```

`records` 是由宿主提供的可迭代数据源。返回同格式独立副本。宿主负责数据查询、文件命名、目标权限、持久化及重试。浏览器通过格式 Worker 复用编译和单份生成，预览在隔离会话加载副本。模板设计器、任意脚本、跨文档事务和外部数据源连接器不在本阶段。

## 实施批次

### P33.1 变量和安全表达式

在 `modules/formats` 编译公共语法树和格式锚点，`modules/protocol` 定义字段、诊断和资源引用。`{{customer}}` 插值，`{{#if paid}}…{{else}}…{{/if}}` 条件，`{{#each lines}}…{{/each}}` 遍历，`{{item}}` 读取当前项，`{{@image logo}}` 使用具名图片。支持字面转义。控制块须成对并位于同一合法结构，不能跨故事区、工作表或幻灯片。编译结果绑定模板版本、格式和选项。通过 P28 位置返回错误字段及起止范围。

只允许自有数据字段、布尔条件、有限字面量比较和显式格式化白名单。禁止原型路径、动态索引、函数调用、递归引用、脚本、文件和网络。输入先校验纯数据，拒绝访问器和循环。默认缺值失败，可显式留空并报告。区分零、假、空串和空集合。固定日期时区与小数规则。数据中的标记按原文一次写入。替换文字按格式转义，绝不当作 XML、公式、HTML 或链接执行。

### P33.2 原生生成

| 格式 | 第一批可交付行为 | 必须拒绝或单列的情况 |
| --- | --- | --- |
| DOCX | 在段内跨 run 匹配，继承首段文字样式。条件选择整段，循环复制完整表格行。图片复用占位框与比例 | 跨字段、受保护区域、跨循环的纵向合并和无法保持的编号关系 |
| XLSX | 整格变量保留数值、布尔和日期类型。复制模板行并平移相对公式，保留绝对引用、样式、行高、合并与有效依赖，重算后保存 | 不把以 `=` 开头的输入当公式。无法安全移动的数组区、外部引用和跨界合并须提前拒绝 |
| PPTX | 在文本框内替换，按绑定到模板页的数组复制整张幻灯片，替换具名图片。重建页序、对象引用、备注及关系，共享只读母版和媒体 | 跨页控制块、未解析跳转、无法重映射的动画目标。文字溢出给诊断 |
| PDF | 只按已支持的表单字段名填文字与复选框，更新外观并在副本中复核 | 不替换任意页面文字，不复制页面循环。禁止写入的表单及签名保护按现有规则处理 |

循环边界使用独立控制行或显式结构绑定，控制标记从结果移除。零项不留标记。PPTX 页循环与 PDF 字段映射由编译选项 `bindings` 指明模板页或字段、数据路径与目标类型。图片仅接受显式给定且解码成功的有界 PNG/JPEG 字节。克隆分配新 ID，未变部件沿用原字节。生成前校验所有目标，失败销毁候选，模板始终只读。

### P33.3 批量与取消

Node 在 P22 线程池复用不可变计划，每项隔离候选、数据、图片和诊断。默认逐项拉取，限制并发与排队，按输入序号返回。单项失败只报告该项，可选首次失败即停止。取消或提前退出后停止取数，释放所有未提交候选，已交付副本由宿主管理。`close` 幂等。这里复用格式自身事务和独立输出。[P34](p34-atomic-batches-and-plugins.md) 负责随后对活动会话开放通用批次。

## 验收标准

1. 从[兼容性矩阵](references/compatibility.md)选含样式表格、相对公式、母版与表单的四份真实原件，保留原件并制作有标记副本。人工登记目标和未改部件。以 0、1、3 项生成，独立解包核对行数、关系 ID、媒体、引用与计算值，独立检查 PDF 字段值和外观。Node 与 Chromium 交叉重开，检查字体、换行、图像和溢出诊断。
2. 固定模板、日期、字体与数据重复生成，内容和结构一致。旧 `fillTemplate` 样例的修订、替换数量、一次撤销不变。跨 run、缺字段、错误嵌套、重复键、恶意表达式、伪图片、公式形字符串和受保护目标均有定位，零网络请求，原件摘要不变。
3. 验收配置为嵌套 8 层、每项最多展开 1,000 个结构单元、累计解码图片 16 MiB、单份输出 32 MiB、同时至多 2 份在途。逐项测边界和超一单位。沿用更低的格式限额，按展开后总量计数。100 份批次混入错误数据、慢写和中途取消，核对序号、失败原因、无跨记录残留、未提交文件与资源回收。
4. 根目录 `bun run check:sdk`、`bun run build`、`bun run pack:sdk`。扩展 P24 的 Node 与 React 消费样例，在 `test-lab/` 运行 `bun run test:browser -- tests/browser/p24-cross-end-delivery.spec.ts --reporter=list`。保存原件 ID、输入清单、计划版本、结果与峰值。
