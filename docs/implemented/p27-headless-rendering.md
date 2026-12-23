# P27 无 DOM 绘制与缩略图

服务端直接从原文件生成缩略图、指定区域和多页图像。

状态为 `implemented`（已随 `0.0.2` 发布至 npm 并经 Full CI `51152301749` 通过）。功能优先级 P0。依赖 [P22](p22-node-sdk.md)、[P26](p26-unified-document-api.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## 调用合同

网盘只取首屏，文档管理系统按需取页，自动化任务逐页消费。以下方法加在 P26 打开的同一会话上。现有 `exportPdf` 保持独立。浏览器仅作画面对照。生产路径不启动浏览器、DOM、外部 Office、原生 CLI 或远程服务，不先导出整份 PDF 再截图。

```ts
import { openDocument } from "@wasmoffice/node";

const doc = await openDocument(input, { fonts, signal });
try {
  const thumb = await doc.renderThumbnail({ maxEdge: 320, signal });
  await store(thumb.bytes);
  if (doc.format === "xlsx") {
    const [sheet] = await doc.sheets();
    if (sheet) await doc.render({
      target: { kind: "sheet", sheetId: sheet.id, range: "B2:H24" },
      output: "rgba", scale: 2, signal,
    });
  }
  if (doc.format === "pdf" || doc.format === "docx") {
    for await (const image of doc.renderPages({ from: 1, to: 3, output: "png", signal })) {
      await store(image.bytes);
    }
  }
} finally {
  await doc.close();
}
```

- 页、幻灯片和区间端点从 1 起算，区间含两端。`render` 接收 `{ kind: "page", page: 2 }`、`{ kind: "slide", slide: 2 }` 或工作表目标。前两者可指定旋转后左上角起算的逻辑点矩形。表格按工作表 ID 和 A1 矩形取格，使用文档行高列宽、隐藏状态、合并和跨界对象裁剪。`renderPages` 对 PPTX 迭代幻灯片，对 XLSX 需给定表 ID 和打印分页设置。无分页信息明确拒绝。
- 缩略图默认取第一页、首个可见幻灯片或首个可见表的有界首屏，等比缩小。无可见目标、非法范围、空交集分别返回诊断。显式选择隐藏内容须另获宿主许可。PPTX 固定静态帧，PDF 按 CropBox 与旋转绘制。选区、光标和临时高亮不进入图像。
- 输出含目标、修订、宽高、逻辑到像素变换、字体替代和降级项。默认白底 sRGB PNG。RGBA 为逐行、直通 alpha、每像素四字节，`stride = width * 4`。透明背景显式选择。返回字节归消费者，跨次调用不复写。

## 实施批次

### P27.1 共用场景

复用 [R3](r3-retained-scene-and-quality-gates.md)、[场景编码](../../modules/layout/src/flat-scene.mbt)、[场景游标](../../packages/wasm/src/abi/scene-cursor.ts)与 [Web 绘制](../../packages/web-core/src/drawing.ts)。MoonBit 根据目标生成有限场景，决定分页、对象顺序、字形轮廓、采样和裁剪。请求 DOCX 后页可推进前置排版，不能预先为所有页生成位图。PPTX 和表格读取不切换活动对象。先做 PDF 单页与 PPTX 单页，再接 DOCX 和表格。

### P27.2 无 DOM 执行器

在 Node Worker 内按需初始化 CPU 绘制模块。先用已有路径、图像解码和字体资源验证纯 Wasm 或纯 JS 后端，记录包体、许可证与可覆盖操作，再固定依赖。禁止默认引入原生动态库。仅执行版本化绘制指令。逐项覆盖路径、字形、变换栈、剪裁、渐变、透明组、遮罩、混合与裁图。先验长度、资源和栈深，未知操作返回目标与操作码。缺字记录替代字体，严格模式拒绝。两会话字体、配置和缓存隔离。[P38](../p38-native-raster.md) 后续适配 C/Rust，沿用此目标、场景和对照数据。

### P27.3 流与预算

用 `next()` 驱动一次一张，首版零预取。固定源、修订和字体代次，变化中止旧流。`break`、取消、消费异常或关闭都释放游标和未交付缓冲。布局、解码、绘制分块、编码和返回前检查取消。单页过限拒绝，不隐式降清晰度。消费方负责已交付字节与临时文件提交。

验收配置为每边最多 4096、总计 8,388,608 像素、单次输出 32 MiB、每任务绘制工作集 96 MiB、每流 100 页。按乘法溢出、行跨度、临时图层、场景、解码图像和编码缓冲先预留再分配。池限制并发预留总量，超额排队可取消。另记引擎、字体常驻和进程峰值。数值用于边界用例，沿用更严格的格式限额。

## 验收标准

1. 根目录 `bun run build`、`bun run pack:sdk`。沿用 [P24](p24-sdk-local-delivery.md) 的外部 Node 26 工程，仅装候选包，在无显示、无外网、无 Office 的环境运行上述样例。检查进程、模块和文件访问。输出 PNG 用独立解码器读取，逐行比对同底色 RGBA。重复两次结果稳定。
2. 从[已有原件](../references/compatibility.md)选 P17 混排跨页表、P16 稀疏合并表、P19 裁剪透明图和 P18 旋转带遮罩 PDF。固定字体与视口，验证首、中、末目标和局部裁剪。先比场景与坐标，再按 R3 的对应区域容差核对 Chromium。没有基线的区域先独立标注。首张返回前其他页的位图分配数为零。
3. 对恰好达限和超过一单位的像素、工作集、页数及离屏图层执行测试。慢消费者停在第二页，确认无后续绘制。解码中取消、坏媒体、字体缺失、旧资源、截断场景和 Worker 退出均不能返回成功空图。连续 20 次中断后检查预留归零和下一请求成功。
4. 记录输入、配置、字节、首张耗时、峰值与降级范围。绘制前后复核修订、历史、活动页、源摘要和再次保存重开结果。无页面写入或文档内容损失。

## 工作树实现与本地验收（2026-12-22）

- **工作树实现**：
  - 实现四格式 MoonBit `render-target.mbt` 及协议/bridge 层 `render*Target`、`decode*ImageRgba`。
  - 实现纯 CPU TypeScript 光栅器 `packages/node/src/raster/{png,path,surface,executor,budget,index}.ts`（零 DOM、零原生模块与第三方 npm 依赖，使用 `node:zlib`），以及 [render.ts](../../packages/node/src/render.ts) 和 [worker-raster.ts](../../packages/node/src/worker-raster.ts)。
- **本地与 `test-lab/` 验收**：
  - Node 26.15.1 与 Bun 1.5.0 通过 P27.1–P27.6：四格式 PNG 缩略图、经 `decodePngRgba` 比对的 PNG 与原始 RGBA 逐字节一致、`renderPages` 提前 `break` 与流前/流中取消、`maxEdge`/`maxPixels`/非法页码拒绝、20 次中断后池恢复、`missing-print-setup` 与 `hidden-target` 拒绝，以及活动目标、选区、修订与历史不变。
  - 私有 `test-lab/`（`elliothux/wasmoffice-test` @ `628e10c59f807f60be8432828a0fb165758307d2`，Playwright Chromium `153.0.8010.12`、`xmllint 20914`、`qpdf 11.9.0`、`pdftotext 24.02.0`、`ffmpeg`）中 `p25-p29-sdk.test.ts` 的 P27 用例通过（注：`editXlsxSheet({ action: "pageSetup" })` 仅在参数偏离默认值如 `orientation: "landscape"` 时写出 `<pageSetup>` XML；DOCX 越界页码返回 `invalid-operation`）。
- **正式发布与验收**：
  - 已随 `0.0.2` 发布至 npm（[Release SDK run `51158362102`](https://github.com/elliothux/wasmoffice/actions/runs/51158362102)，[Full CI run `51152301749`](https://github.com/elliothux/wasmoffice/actions/runs/51152301749) 1,613 条浏览器用例全绿）。
