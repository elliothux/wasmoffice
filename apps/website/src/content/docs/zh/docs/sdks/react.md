---
title: React SDK
description: 使用 @wasmoffice/react 嵌入四类可组合 React 19 编辑器、slots 插槽与 CSS 主题变量。
---

React 入口统一由 `@wasmoffice/react/<format>` 提供，导出 `DocxEditor`、`XlsxEditor`、`PptxEditor`、`PdfEditor` 以及命令式 `mountEditor`。

## 基本挂载

```tsx
import { useRef } from "react";
import { DocxEditor, type MountedEditor, type SavedDocument } from "@wasmoffice/react/docx";

type Props = {
  bytes: Uint8Array;
  persist: (output: SavedDocument) => Promise<void>;
};

export function MyDocx({ bytes, persist }: Props) {
  const ref = useRef<MountedEditor>(null);
  return (
    <div style={{ height: 680 }}>
      <DocxEditor
        ref={ref}
        document={{ name: "demo.docx", bytes }}
        locale="en-US"
        theme="dark"
        mode="edit"
        onSave={persist}
      />
    </div>
  );
}
```

宿主实现 `persist`。若输出含 `stream`，先完整读到结束。仅在写入成功后兑现 Promise。失败时抛出错误，编辑器会保留未保存状态。

容器必须具有可测量的高度。组件卸载时会自动释放实例与 Worker；若需先提示用户保存未提交修改，请在卸载前调用 `ref.current?.close()`。

## 使用 slots 组合自定义 UI

默认外壳支持替换 `toolbar`、`navigation`、`properties`、`status`、`actions` 五个插槽：传入函数渲染自定义内容，传入 `null` 隐藏该区域，省略则使用默认 UI。

- 每个插槽接收 `EditorSlotContext`，包含 `commands`、`snapshot`、`mode`、`portal` 与 `focus()`。
- 涉及选区操作的自定义弹层，请先调用 `commands.captureTarget()` 再传给 `commands.execute(id, target)`。
- 实际演示：[自定义 Toolbar 与 slots 插槽](/zh/examples/sdk/custom-toolbar-slots/)。

## CSS 变量动态换肤

在编辑器容器或祖先节点设置 `--wasmoffice-editor-*` 变量即可定制外观，**UI 主题不会改变文档纸张本身色彩**：

```css
.host {
  --wasmoffice-editor-accent: #09bc8a;
  --wasmoffice-editor-surface: #04120e;
  --wasmoffice-editor-workspace: #010907;
  --wasmoffice-editor-radius: 10px;
  --wasmoffice-editor-font-size: 14px;
  --wasmoffice-editor-density: 1.05; /* range 0.8–1.25 */
}
```

实际演示：[CSS 变量动态换肤](/zh/examples/sdk/custom-theme-vars/)。

## 实时协作 UI

从 `@wasmoffice/react/collaboration` 导入 `useCollaboration`、`CollaborationStatusBar`、`CollaborationPresenceBar`、`CollaborationConflictPanel` 与 `CollaborationOverlayHost`，并向 `OfficeEditor` 传入 `collaboration={room}`（替代 `document`）。详见 [实时协作 SDK](/zh/docs/sdks/collaboration/)。
