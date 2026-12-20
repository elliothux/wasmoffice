# 按变更选择定向检查

选择能证明用户操作和受影响边界的最小检查。命令、工具版本及证据规则见[测试说明](testing.md)。浏览器验收覆盖 Chrome/Chromium 和现有输入方式。

## 选择检查

| 变更 | 默认检查 |
| --- | --- |
| 文档、注释与机械重命名 | 直接审阅，运行 `git diff --check`，核对受影响的链接、命令与状态。证据表变更用生成器的 `--check` 校验。 |
| UI 文案、标签和样式 | 直接审阅受影响界面。焦点、键盘、命中范围、无障碍或文档外观变化时，运行对应的 Chromium 用例。 |
| 局部格式解析、排版或计算 | 定向运行所属 MoonBit 包的 `moon test`。用独立输入或上游预期覆盖受影响的格式边界。改变用户看到的页面、数据或输出时，加对应浏览器操作或独立文件检查。 |
| 保存、历史、恢复与释放 | 检查提交、拒绝、撤销重做、保存重开及非目标内容保留。使用独立 ZIP/XML、qpdf、Poppler 或参考应用核对输出。涉及宿主状态时，验证旧请求、失败后再次编辑、关闭和资源释放；用 `test:chaos-edit` 补故障路径。 |
| ABI、Worker、`FlatSceneBuffer` 或合成器 | 运行公开构建、接口与静态检查，覆盖传输、过期帧、位图所有权和缓存回退。按实际影响选择各格式的 Chromium 流程，比较局部绘制和完整重绘。核心宿主边界变化时运行 `test:p16-core`。 |
| 字体、视觉与性能 | 用 `test:visual-diff` 检查固定字体和参考输出。性能或资源路径用 `test:perf-gate` 测量大小输入的延迟、请求数量及释放；同输入、同构建条件记录结果。 |
| 跨功能链的高风险改动 | 先列出共享风险，组合核心、打包、浏览器与独立输出证据。定向检查无法覆盖该风险时，从仓库根运行完整 `bun run test`。 |

## 各层入口

- **核心**。从仓库根按[开发说明](development.md#命令与开发预览)准备依赖，再用 `moon test -p <package>` 选择受影响包。Wasm 专用桥接按实际后端验证。
- **公开包**。从仓库根运行 `bun run check`。导出或生成接口改变时运行 `bun run api`，分发产物或生产 Worker 改变时运行 `bun run build`，再核对实际包入口及消费方式。
- **私有单元和浏览器**。在 `test-lab/` 运行 `bun run test:unit`，或用 `bun test <test-file>` 选择具体文件。浏览器使用 `bun run test:browser -- <spec-file> --grep '<case-name>' --reporter=list`，以真实操作验证受影响流程。
- **独立质量门禁**。根目录构建完成后，在 `test-lab/` 根据风险运行 `test:visual-diff`、`test:chaos-edit` 或 `test:perf-gate`，本机语料调查用 `audit:corpus`。记录实际用例、退出码和参考分歧。[命令与报告](testing.md#独立执行档)
- **无浏览器核心**。根目录构建完成后，在 `test-lab/` 运行 `bun run test:p16-core`。Node 和 `moonrun` 验证各单格式引擎的导入表及四格式读写与输出；浏览器交互由定向 Chromium 用例覆盖。[R2.3](../implemented/r2-architecture-and-performance.md#无浏览器核心验证)

历史批次、逐项结果和原有限制归私有 `cases/history/*.json`。当前结论以执行过的输入、操作、构建和环境为准。
