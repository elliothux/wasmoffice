---
title: 引擎加载与崩溃恢复
description: loadEngine 编译缓存、HTTP Range 206 流式打开、IndexedDB 确认日志与错误诊断。
---

## 共享加载与缓存

`loadEngine(source, signal?)` 接受 `{ url, build }`、`Uint8Array` 或已编译的 `WebAssembly.Module`。同一 URL 与构建身份会复用获取和编译结果（最多缓存 4 个引擎来源）。活动编辑器各自独占 Worker，关闭后的空闲 Worker 最多保留 15 秒供同构建复用。

## Worker 丢失与跨会话恢复

四格式 React 编辑器默认在同源 IndexedDB 维护确认日志：

- 传入 `recovery: { key, maxTransactions, maxBytes }` 可指定稳定文档键与预算（默认最多 16,384 个重放事务、4 GiB 有效载荷）。
- 传入 `recovery: false` 可改为仅内存恢复（适用于在线演示场景，避免写入本地日志）。
- 启用实时协作时，已确认恢复日志条目会附带可选 `txId` 与 `collaborationGeneration` 元数据，确保离线重放不会重复提交事务。
- 当 Worker 异常退出时，用户可点击「恢复编辑」基于原件和确认日志重放恢复；若校验失败仍可下载最近一份已验证的 `-recovery` 副本。

## 失败阶段与错误对象

加载或打开失败时，`DocumentError` 会明确标注：

- `stage`：`engine`（Wasm 编译）、`worker`（创建或启动）、`font`（字体读取或注册）等。
- `code`、`part`、`offset`、`resource` 与原始 `cause`。
- 原子拒绝的编辑不会破坏现有修订历史，也不会触发恢复流程。
