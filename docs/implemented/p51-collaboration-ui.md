# P51 多人光标、选区与冲突处理

用户能识别同伴位置、跟随编辑并安全处理分叉。

状态为 `implemented`（随 `0.0.4` 发布）。功能优先级 P2。依赖 [P28](p28-structured-extraction.md)、[P31](p31-viewport-interaction.md)、[P48](p48-xlsx-collaboration.md)、[P49](p49-docx-collaboration.md)、[P50](p50-pptx-pdf-collaboration.md)。对应 [#6](https://github.com/elliothux/wasmoffice/issues/6)。[实施与完成口径](../references/roadmap.md#实施与完成口径) · [定向检查](../references/testing.md)

## P51.1 让嵌入方控制协作界面

[P47](p47-collaboration-sdk.md) 提供连接和基础在线事件。本阶段交付框架无关的选区发布、跟随与解决冲突接口，以及可组合的 React 控件（`@wasmoffice/react/collaboration`）。下例是客户端挂载后的用法。自定义界面与默认 UI 订阅同一份快照。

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

- `useCollaboration` 从 `getSnapshot()` 读稳定快照并在卸载时解除订阅。组件由[现有 React 入口](../../packages/react/src/index.tsx)按需接入。SSR 只展示未连接状态。StrictMode 双挂载和切换文档不得重复连接、重复监听或释放宿主拥有的句柄。
- `setPresence` 仅允许当前副本更新已授权的选区和活动种类。服务端附加身份，用户可关闭位置共享。只读用户按授权观看或共享位置，禁止发送修改。Agent 显示为独立参与者，标明执行中的工具类别，不发送提示词、剪贴板、输入法草稿或未批准正文。

## P51.2 从逻辑锚点到屏幕

1. `PRESENCE` 帧带代次、连接会话、单调计数和相对选区。每连接仅保留最新状态。忽略旧计数、旧连接和错代次。默认常量位于 `DEFAULT_COLLABORATION_BUDGET`：`presenceCoalesceMs = 80`、`presenceHeartbeatMs = 20_000`、`presenceExpiryMs = 45_000`（按接收端单调时间计时）、`maxPresenceBytes = 4_096`、`maxPresencePeers = 100`。显式离开立即清除。断线后拒绝迟到帧复活旧会话。超限按策略折叠，仅保留人数。背压时先丢在线帧，事务仍可靠投递。
2. 工作表使用 [P48](p48-xlsx-collaboration.md) 轴 ID 与范围方向，正文使用 [P49](p49-docx-collaboration.md) Story 相对端点，幻灯片和 PDF 用 [P50](p50-pptx-pdf-collaboration.md) 的对象及页内坐标。先在当前副本上解析为本地修订的位置，再调用 [P28 reveal](../../packages/web-core/src/reveal.ts)。一次性搜索位置失效时重解析，禁止跨代次复用。缺更新时暂隐，目标被删显示不可定位。
3. 普通模式仅绘制当前可见页或视口。借助[覆盖层](../../packages/web-core/src/gesture-overlay.ts)和[交互会话](../../packages/web-core/src/interaction-session.ts)处理冻结窗格、缩放、旋转、嵌套组和屏幕像素比。离屏只给方向或页签提示。跟随由用户显式开启，切换页前保护草稿，手动滚动、输入、Esc 或目标离线立即退出。远端事件不抢焦点，不写本地选区或历史。
4. [输入法](../../packages/web-core/src/text-input.ts)组合期间保留本地输入，延迟跳转和依赖布局的跟随。组合结束重算目标。多人同点显示可展开名单，颜色同时配名称或图标。键盘可到达参与者、冲突项和返回原位按钮。读屏仅播报状态变化，避免逐帧播报位置。

## P51.3 冲突和保存反馈

| 状态或操作 | UI 合同 |
| --- | --- |
| 本地未持久化、已记本地、待确认、已同步、文件已保存 | 用 P47 三种完成凭据独立判断。显示未确认数量及保存覆盖的版本。离开前对未落盘编辑给出明确提示 |
| 同格候选、相反的修订决定、移动冲突 | 展示作者、原值、各自结果和定位，按候选集合提交选择。状态已过期则刷新预演。不能静默采用最后到达者 |
| 拒绝分支 | `exportLocalCopy`、保留草稿、经确认放弃或预演后重提。使用 P35 差异和 P34 批次，`previewId` 绑定权限、代次、前沿和目标摘要。重提产生新事务。AI 修改另走 P36 审阅 |
| 撤权、失效、资源不足 | 停止相应写入，清除不可读的在线信息，按授权提供恢复路径。禁止把断线降级成覆盖源文件的本地保存 |

## 参考与已交付实现

- 参考：[Yjs Awareness](https://docs.yjs.dev/api/about-awareness)、[BetterOffice XLSX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/xlsx/src/collaboration/awareness.ts)、[PPTX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/packages/pptx/src/collaboration/presence.ts)、[DOCX](https://github.com/openooxml/betteroffice/blob/62605af397a309cb81c86aed8b8453a54a4edf22/crates/docx-edit/src/presence.rs)、[ONLYOFFICE Word](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/word/Editor/CollaborativeEditing.js#L478) 与 [PDF](https://github.com/ONLYOFFICE/sdkjs/blob/72b0421c0bbf9d01eed9cf14834ae47eb2df1b50/pdf/src/CollaborativeEditing.js#L113)。
- **已交付组件**（`packages/react/src/collaboration/`，经 `@wasmoffice/react/collaboration` 与 `@wasmoffice/react` 导出）：
  - `use-collaboration.ts`：`useCollaboration`、`DISCONNECTED_COLLABORATION_SNAPSHOT`。
  - `status-bar.tsx`：`CollaborationStatusBar`、`deriveCollaborationStatus`。
  - `presence-bar.tsx`：`CollaborationPresenceBar`。
  - `conflict-panel.tsx`：`CollaborationConflictPanel`。
  - `overlay-host.tsx`：`CollaborationOverlayHost`。
  - `types.ts`：`compareCollabSeq`、`formatCollabSeq` 及快照/冲突/覆盖层类型。
- **在线状态核心**（`packages/collaboration/src/presence.ts`）：`PresenceManager`、`encodePresenceFrame`、`decodePresenceFrame`、`sanitizePresenceState`（拒绝 `imeDraft`、`draft`、`clipboard`、`prompt`）。

## 验证结果与未覆盖范围

- **Chromium E2E（Playwright，`test-lab/`）**：
  - `tests/browser/p51-collaboration-ui.spec.ts`：3/3 通过——双 Chromium 上下文 + Node Agent（`isAgent: true`, `toolCategory: "format"`）挂载真实 React 19 `CollaborationStatusBar`、`CollaborationPresenceBar`、`CollaborationConflictPanel`、`CollaborationOverlayHost`，验证颜色+图标+名称与 `Agent · format`、独立保存状态、1.5x 缩放 / 滚动离屏指示 / resize / 目标删除跟踪（722ms）；100 参与者 60 Hz 移动洪泛经 `PresenceManager` 节流（`<= 6` 帧）、100 跟踪 + 5 折叠、5/5 TX 无丢失、`+45.5s` 过期后 0 残留（723ms）；纯键盘流（`Enter`/`Space`/`Escape`）、同用户双标签、过期预演刷新与幂等双击（`resolveCount: 1`）、旧保存回执防护（`v5` 胜过 `v2-stale`）、撤权 `role="alert"` 与 `Export local copy`、关闭期间重连卸载零监听泄漏（1.0s）。
  - 既有回归扩展通过：`xlsx-cell-ime.spec.ts` 4/4、`panel-find-ime.spec.ts` 4/4、`p39-copilot.spec.ts` 3/3。
- **未验证范围**：非 Node 多语言绑定与真实多用户广域网延迟未测。
