# P38 Rust 宿主与原生绘制

同一场景在首个原生宿主中输出图像。

状态为 `planned`。功能优先级 P2。依赖 [P27](implemented/p27-headless-rendering.md)、[P37](p37-native-cli.md)。对应 [#1](https://github.com/elliothux/wasmoffice/issues/1)、[#3](https://github.com/elliothux/wasmoffice/issues/3)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

首个宿主选 Rust，接 [P37](p37-native-cli.md) 的 C 接口。原生绘制后端试用 tiny-skia，先核查所需操作与依赖许可。复用 [场景结构](../packages/wasm/src/abi/flat-scene.ts)、[解码游标](../packages/wasm/src/abi/scene-cursor.ts)、[绘制实现](../packages/web-core/src/drawing.ts)与 [R3 基线](implemented/r3-retained-scene-and-quality-gates.md)。P27 已规划 Node 无 DOM 绘制，不依赖 Rust 或 CLI。本阶段仅交付 Rust 可嵌入库和 CLI 图像输出。沿用 P27 的目标、坐标、资源预算、颜色和错误语义。新增场景指令只能在共用协议定义一次。桌面界面归 [P45](p45-client-adapters.md)。

### 实现归属

Rust 绑定负责会话与原生资源所有权。独立绘制库消费二进制场景，不持有可变文档。MoonBit 仍决定字形、文字位置、剪裁与采样。用同一绘制库服务 CLI 与后续宿主。

## 实施批次

1. **P38.1 宿主**。Rust 封装上下文、字体、区间读取器、取消和流式输出。按所有权释放资源。命令队列串行操作单会话。后台线程只发布不可变场景和有明确寿命的资源。若 C 输出为借用，先复制再跨线程持有。
2. **P38.2 场景解码**。从 [MoonBit 场景编码](../modules/layout/src/flat-scene.mbt)的同一操作定义生成或校验 Rust 与 TS 游标。验证版本、长度、操作码、资源索引与嵌套深度。逐项覆盖路径、变换、裁剪、字形轮廓、图像采样、渐变、遮罩、透明组和混合模式。未知操作给出定位，不能略过后报告成功。
3. **P38.3 图像输出**。先输出一页或一段工作表，再接 CLI 的 `render`。显式选择页、比例与像素上限。按会话、内容身份、资源代次和缩放缓存脏区。换字体、媒体或源时失效。超预算时按块输出或拒绝。
4. **P38.4 对照**。同一输入使用显式字体、色彩设置和视口。先核对场景与几何，再与 P27 的 PNG/RGBA 和 Chromium 像素三方对照。出现差异时分别定位核心场景、解码和栅格步骤。沿用已登记阈值。新增场景先记录独立参考和容差理由。

## 验收标准

- 用混排 DOCX、合并网格 XLSX、裁剪透明图片 PPTX、含渐变和软遮罩 PDF 覆盖各类操作。每类有可核查的像素区域与参考。全量重绘与增量重绘结果一致。
- 两个不同字体配置的会话并发运行，注销一个后另一个可继续绘制和保存。重复打开关闭无未释放句柄。传入截断场景、过大画布或过期资源时拒绝且不污染缓存。
- 在无 DOM 环境从外部工程打开、修改、输出 PNG、保存重开。记录实际支持的操作集合和差异。不能以 CLI 正常退出替代画面核对。
