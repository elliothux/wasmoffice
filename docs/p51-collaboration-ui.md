# P51 多人光标、选区与冲突处理

用户能识别同伴位置、跟随编辑并安全处理分叉。

状态为 `planned`。功能优先级 P2。依赖 [P28](implemented/p28-structured-extraction.md)、[P31](implemented/p31-viewport-interaction.md)、[P48](p48-xlsx-collaboration.md)、[P49](p49-docx-collaboration.md)、[P50](p50-pptx-pdf-collaboration.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](references/roadmap.md#实施与完成口径) · [定向检查](references/testing.md)

## P51.1 让嵌入方控制协作界面

[P47](p47-collaboration-sdk.md) 提供连接和基础在线事件。本阶段交付框架无关的选区发布、跟随与解决冲突接口，以及可组合的 React 控件。下例是客户端挂载后的拟议用法。自定义界面与默认 UI 订阅同一份快照。

```tsx
import type { CollaborationRoom } from "@wasmoffice/collaboration";
import { OfficeEditor, useCollaboration } from "@wasmoffice/react";

function SharedEditor({ room }: { room: CollaborationRoom }) {
  const { peers, pendingCount, conflicts } = useCollaboration(room);
  return <>
    <output aria-live="polite">{pendingCount} pending, {conflicts.length} conflicts</output>
    {peers.map(peer => <button key={peer.replicaId}
      onClick={() => room.follow(peer.replicaId)}>{peer.displayName}</button>)}
    <OfficeEditor collaboration={room} />
  </>;
}
```

```ts
const stop = room.on("presence", renderPeers);
room.setPresence({ selection, activity: "editing" });
room.stopFollowing();
await room.resolveConflict({ branchId, action: "reapply", previewId, signal });
room.setPresence(null);
stop();
```

- `useCollaboration` 从 `getSnapshot()` 读稳定快照并在卸载时解除订阅。组件由[现有 React 入口](../packages/react/src/index.tsx)按需接入。SSR 只展示未连接状态。StrictMode 双挂载和切换文档不得重复连接、重复监听或释放宿主拥有的句柄。
- `setPresence` 仅允许当前副本更新已授权的选区和活动种类。服务端附加身份，用户可关闭位置共享。只读用户按授权观看或共享位置，禁止发送修改。Agent 显示为独立参与者，标明执行中的工具类别，不发送提示词、剪贴板、输入法草稿或未批准正文。

## P51.2 从逻辑锚点到屏幕

1. `PRESENCE` 帧带代次、连接会话、单调计数和相对选区。每连接仅保留最新状态。忽略旧计数、旧连接和错代次。首轮采用 80 ms 合并发送、20 秒心跳、45 秒未更新即清除，按接收端单调时间计时。显式离开立即清除。断线后拒绝迟到帧复活旧会话。每帧最多 4 KiB，每个房间最多跟踪 100 位在线参与者，超限按策略折叠，仅保留人数。背压时先丢在线帧，事务仍可靠投递。
2. 工作表使用 [P48](p48-xlsx-collaboration.md) 轴 ID 与范围方向，正文使用 [P49](p49-docx-collaboration.md) Story 相对端点，幻灯片和 PDF 用 [P50](p50-pptx-pdf-collaboration.md) 的对象及页内坐标。先在当前副本上解析为本地修订的位置，再调用 [P28 reveal](../packages/web-core/src/reveal.ts)。一次性搜索位置失效时重解析，禁止跨代次复用。缺更新时暂隐，目标被删显示不可定位。
3. 普通模式仅绘制当前可见页或视口。借助[覆盖层](../packages/web-core/src/gesture-overlay.ts)和[交互会话](../packages/web-core/src/interaction-session.ts)处理冻结窗格、缩放、旋转、嵌套组和屏幕像素比。离屏只给方向或页签提示。跟随由用户显式开启，切换页前保护草稿，手动滚动、输入、Esc 或目标离线立即退出。远端事件不抢焦点，不写本地选区或历史。
4. [输入法](../packages/web-core/src/text-input.ts)组合期间保留本地输入，延迟跳转和依赖布局的跟随。组合结束重算目标。多人同点显示可展开名单，颜色同时配名称或图标。键盘可到达参与者、冲突项和返回原位按钮。读屏仅播报状态变化，避免逐帧播报位置。

## P51.3 冲突和保存反馈

| 状态或操作 | UI 合同 |
| --- | --- |
| 本地未持久化、已记本地、待确认、已同步、文件已保存 | 用 P47 三种完成凭据独立判断。显示未确认数量及保存覆盖的版本。离开前对未落盘编辑给出明确提示 |
| 同格候选、相反的修订决定、移动冲突 | 展示作者、原值、各自结果和定位，按候选集合提交选择。状态已过期则刷新预演。不能静默采用最后到达者 |
| 拒绝分支 | `exportLocalCopy`、保留草稿、经确认放弃或预演后重提。使用 P35 差异和 P34 批次，`previewId` 绑定权限、代次、前沿和目标摘要。重提产生新事务。AI 修改另走 P36 审阅 |
| 撤权、失效、资源不足 | 停止相应写入，清除不可读的在线信息，按授权提供恢复路径。禁止把断线降级成覆盖源文件的本地保存 |

## 参考与验收

- [Yjs Awareness](https://docs.yjs.dev/api/about-awareness) 对照时钟、过期与移除事件。[BetterOffice XLSX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/awareness.ts) 和 [PPTX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/pptx/src/collaboration/presence.ts) 对照广播间隔、过期、名称和数量上限。[DOCX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/presence.rs) 对照 `resolve_sticky_selection`。[ONLYOFFICE Word](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/CollaborativeEditing.js#L478) 与 [PDF](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/pdf/src/CollaborativeEditing.js#L113) 用于核对重排后光标与标签位置。
- 两个 Chromium 上下文加 Node Agent，使用 P48–P50 真实样本。在离线补发、窗口缩放、跨页、冻结区和删除目标时检查锚点。注入 100 个参与者各每秒 60 次移动，记录帧量及堆峰值。发送频率符合节流，事务无丢失，45 秒过期后不残留标签，卸载后监听和定时器归零。
- 仅用键盘走完跟随、取消、冲突预演、撤权和另存。测试旧保存回执、关闭期间重连、同一用户双标签和重复点击。在 `test-lab/` 扩展并运行 `bun run test:browser -- tests/browser/xlsx-cell-ime.spec.ts tests/browser/panel-find-ime.spec.ts tests/browser/p39-copilot.spec.ts tests/browser/p34-plugins.spec.ts --reporter=list`。
