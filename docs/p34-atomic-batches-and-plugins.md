# P34 原子批量编辑与宿主插件

组合编辑一次提交、撤销和恢复，接入受信任插件。

状态为 `planned`。功能优先级 P2。依赖 [P23](implemented/p23-web-commands-and-react.md)、[P21](implemented/p21-typed-command-protocol.md)。对应 [#2](https://github.com/elliothux/wasmoffice/issues/2)、[#5](https://github.com/elliothux/wasmoffice/issues/5)。[实施顺序与交付规则](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## 起点与合同

先接通 XLSX 两次值写入。当前[单次提交](../modules/formats/src/xlsx/transaction.mbt)会推进历史、修订和计算。逐条调用后再撤销无法保证原子性。复用 [P15 确认日志](../packages/web-core/src/recoverable-connection.ts)、[恢复游标](../modules/bridge/src/common/recovery.mbt)和 [P21](implemented/p21-typed-command-protocol.md) 的操作分类。参考 [ONLYOFFICE 事务与重算](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/cell/model/History.js#L1409-L1459)。

### 实现归属

在 `modules/formats` 各格式原有提交点构造候选。bridge 负责命令分类、批次解码与回执。宿主的 `transaction` 构造器只收集可提交操作，回调抛错时不发送。定义单一 `plugins` 注册路径，由格式会话、web-core 与 React 包依次消费对应能力。

## 实施批次

先独立交付 P34.1。四格式成功、失败回滚、撤销与崩溃重放通过后再启用 P34.2。P35 和 P46 只使用事务合同，不要求安装插件。

### P34.1 核心事务

- `ExecuteBatch` 输入为会话内基准修订、标签、有序命令与附件。首版全部原子执行。拒绝空批、跨文档、嵌套、保存、导出、撤销、文件切换及外部调用。限制总命令、附件、候选状态、历史与计算工作量。
- 在隔离候选中逐步校验权限、坐标和依赖。后一步读取前一步结果。必要时中途重算。保留原始日期、随机输入和资源引用。任何错误返回子命令位置、原因和受限诊断。丢弃候选，不向订阅者发中间状态。
- 提交前再次校验基准与队列目标。有实际修改时只推进一次修订，写一条历史，发布最终选区、脏区和计算结果。空效果批不增加历史。扩展到 DOCX 文本与格式、PPTX 对象文字与位置、PDF 便笺和表单。按格式明确可批处理列表。
- 预演只返回有界差异与验证结果。确认时核对候选身份，过期须重新预演。Worker 日志记录完整批次与一次回执。仅在日志确认后通知宿主。重放禁止再次触发外部副作用。

### P34.2 插件注册

采用[三层补充方案](https://github.com/elliothux/wasmoffice/issues/2#issuecomment-7851966822)的 `plugins` 入口。宿主显式装载受信任代码。按插件 ID、格式和会话隔离。重复 ID、冲突快捷键及不支持的能力在安装前报告。部分安装失败按逆序释放。

1. `CorePlugin` 无 DOM。`beforeCommand` 按注册顺序允许、拒绝或改写。改写仍受核心检查。`beforeSave` 先在候选中准备变更，失败保留原稿。`onCommit` 观察已确认结果，监听器异常不反转提交。
2. `WebHostPlugin` 复用 [P23](implemented/p23-web-commands-and-react.md) 命令、菜单、快捷键和目标验证。接入剪贴板拒绝、实例内覆盖层、选区订阅。异步完成后复核目标。
3. `ReactEditorPlugin` 提供面板、工具栏控件和 React 覆盖层。Portal 只进入实例容器。关闭面板恢复焦点。换文档或卸载时中止请求并释放。异步函数与对象归 [P43](p43-functions-and-objects.md)。

## 验收标准

- 同一批修改 A2 与 B2，C2 引用两者。只看到最终值、一条历史、一次提交事件。一次撤销和重做还原两格、公式与选区。四格式各做一次成功和第二步失败。
- 第二步越界、保护拒绝、预算不足或被拦截时内容、修订、历史、选择、已确认日志完全不变。测试改写命令试图越权和重复入批。
- 扩展私有 `wasmoffice-p15-4-crash-replay.spec.ts` 和 `wasmoffice-p15-4-checkpoint.spec.ts`。在执行中、回执后日志确认前、确认后三处终止 Worker。恢复只出现完整确认批次，重复恢复不重复写入。
- 同一核心插件可在无 DOM、普通 Web 和 React 运行。两个实例互不影响。测试菜单调用、IME、异步换选区、注册失败、注销重装和保存取消。
