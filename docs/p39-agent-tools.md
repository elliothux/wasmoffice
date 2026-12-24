# P39 Agent 工具、MCP 与 Copilot

跨入口使用同一套授权工具，按步骤生成与复核。

状态为 `planned`。功能优先级 P2。依赖 [P36](implemented/p36-reviewable-ai-edits.md)、[P37](implemented/p37-native-cli.md)。对应 [#4](https://github.com/elliothux/wasmoffice/issues/4)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与范围

在 [P36](implemented/p36-reviewable-ai-edits.md) 的权限、审计和确认基础上接入工具。先做本地 CLI 与 MCP 标准输入输出。定位和引用沿用 P28，Node 图片工具使用 [P27](implemented/p27-headless-rendering.md)，其他宿主使用 [P38](implemented/p38-native-raster.md) 或 [Web Worker 绘制](../packages/web-core/src/worker-raster.ts)，AI 公式待 [P43](p43-functions-and-objects.md) 交付后选配，不阻塞本阶段。缺少能力时从工具清单移除。网络服务、外部 Agent 安装与真实模型调用都不是默认动作。

### 实现归属

工具描述从协议生成后按授权筛选，MoonBit 核验输入和候选。CLI、MCP 适配器与 Web 插件复用同一工具目录。技能加载、网络和流式 UI 由宿主提供，不进入格式引擎。

## 实施批次

1. **P39.1 工具目录**。从 [P21](implemented/p21-typed-command-protocol.md) 已批准的操作投影工具名、参数、权限、预算和结果。统一 CLI、MCP 与编辑器的校验、预演和错误码。支持目录后按块读取、定位引用、完整与精简模式。按需获取指南。只暴露当前工作区和本次授权文档。
2. **P39.2 编排**。宿主注入支持流式和取消的模型传输。按会话保存必要的工具调用关联。技能注册拒绝重名。按需加载已批准目录中的 `SKILL.md`。区分模型提示、宿主权限和不可信文档。限制轮数、重试、字节和工具时间。根据实际回执核对最终描述。设置变更和记忆须可查看、撤回。
3. **P39.3 演示稿**。`deck_start` 固定主题与提纲，`deck_page` 校验页面结构和文字测量，`deck_build` 拒绝缺页，`deck_replace` 只重做指定页。接通页面审计、编号缩略图和元素裁剪。受限内容无法安全过滤时禁用整张图片。修改后再次审计，由用户确认候选。
4. **P39.4 交互**。通过 React 插件接入任务面板、选区快捷操作、斜杠命令和内联建议。Tab 接受、Esc 放弃，不抢输入法。引用只在来源版本有效时跳转。DOCX 使用修订，XLSX/PPTX 采用候选差异。
5. **P39.5 可选扩展**。以下内容按依赖单独验收。`AI.EXTRACT`、`AI.CLASSIFY`、`AI.TRANSLATE` 复用自定义函数的批处理和缓存策略。默认不在工作簿持久化敏感结果。HTTP 模式须另验认证、来源限制、会话隔离和取消。外部技能与迁移工具只生成可审阅的本地文件。

## 验收标准

- 用记录式模拟模型驱动 CLI、MCP 和面板。相同授权下工具定义、拒绝原因、预演与提交结果一致。越权路径、伪造引用、重复工具名、恶意文档指令和超过轮数均不产生额外权限或写入。
- 制作三页演示，验证缺页拒绝、单页修复与其他页不变。检查缩略图编号、裁剪坐标、预算和隐藏标记零泄露。批准后一步撤销，拒绝后正文无变化。
- 模拟断网、工具失败、重复回执、窗口关闭、模型切换及缓存失效。无成功回执时界面不得显示已编辑或已保存。重开和重放不发起付费调用。
