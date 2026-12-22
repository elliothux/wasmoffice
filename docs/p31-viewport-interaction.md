# P31 分页复用、视口资源与交互

长文档连续编辑、跨页回访和命中保持一致。

状态为 `planned`。功能优先级 P1。依赖 [R3](implemented/r3-retained-scene-and-quality-gates.md)、[P15](implemented/p15-streaming-runtime-and-recovery.md)、[P23](implemented/p23-web-commands-and-react.md)。对应 [#3](https://github.com/elliothux/wasmoffice/issues/3)、[#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与边界

[分页代码](../modules/layout/src/pagination-body.mbt)已有公共前后缀、位置收敛和尾部复用。[R3](implemented/r3-retained-scene-and-quality-gates.md) 已维护保留场景和按需媒体。先定位残余开销，再选择分支。现有正确路径保留为差分参照。与 [P25](implemented/p25-xlsx-sparse-streaming.md) 中的行块缓存分开计量。

## 实施批次

1. **P31.1 建立对照**。固定 500 页 DOCX，分别改第 3 页、中间页、末页。记录比较过的块数、实际重排页、复用页、位置平移和场景生成量。另测 PPTX 200 页、PDF 300 页的首中末往返。Chrome 记录输入至下一帧的分位耗时、丢帧与 Worker 往返。
2. **P31.2 DOCX**。若尾部遍历占主要开销，按段落、表格与节建立平衡块索引。子树维护块数、UTF-16 长度、源范围、布局代次和可复用高度。编辑仅使有关路径失效。分页比较行起点、纵坐标、版心、奇偶页、分栏、浮动锚点和脚注状态。相同后复用尾部并延迟更新索引。页码域或换节引起连锁变化时继续排版。树查找复杂度不能代表整次布局。
3. **P31.3 视口资源**。按格式接入 [PPTX 源区间](../modules/formats/src/pptx/image-span.mbt)与 [PDF 区间保存](../modules/formats/src/pdf/input-range-save.mbt)。按字节预算保留当前和邻近页，固定共享母版、活动媒体和未写回资源。换页取消预取，淘汰可重建的解码结果。保留原始来源和未保存修改。按需重载失败时可诊断且可重试。
4. **P31.4 命中与预览**。若命中往返阻塞操作，MoonBit 在可见页输出 `PageGeometryIndex`，含对象变换与层叠、双向文本光标停靠点与亲和性、行列边界和合并范围。绑定文档、修订、布局和视口。平台只做坐标变换、查表和拖动预览。过期时重新取数。指针释放由核心复核并只提交一次。

## 验收标准

- 扩展私有 `p15-2-stream.spec.ts`、`docx-p17-layout.spec.ts` 及 `tools/p17-docx-perf.mbtx`。缓存与冷排的页数、锚点、行位置、PDF 和正文一致。局部收敛样本验证实际跳过未变尾部，另用脚注、奇偶页和浮动表验证必要扩散。
- 反复回访媒体页，内存受预算约束，重载后像素正确。取消、保存、重开后未改媒体逐字节一致。共享资源不因离开页面而误删。
- 合并单元格、RTL、连字、中文组合、缩放和旋转对象均与核心命中一致。记录同一设备下优化前后结果。120 Hz、8.3 ms 帧和单次命中目标仅用于测量，未实测不作承诺。没有证据支持的重构保留为未实施。
