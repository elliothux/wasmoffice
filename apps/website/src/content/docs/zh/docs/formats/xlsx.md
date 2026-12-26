---
title: XLSX 电子表格
description: XLSX 网格编辑、公式依赖重算、动态数组、透视表、条件格式与 CSV/TSV 导入。
---

`xlsx.wasm` 由核心管理工作表模型、公式依赖图、计算结果、透视表与视图状态。视口单元格通过紧凑数组穿过 Wasm 与 Worker 边界。

## 支持的核心能力

- **网格与公式**：单元格读写、依赖自动重算、动态数组溢出与基础日期/数值格式。
- **数据分析**：数据透视表、条件格式、排序筛选、分列、去重、合并计算、小计与 Goal Seek（支持 `AbortSignal` 取消）。
- **分隔文本导入**：打开 `.csv` / `.tsv` 时默认按文本导入，可显式开启识别数字、日期或公式。
- **保存与打印**：原生 `.xlsx` 保存与基础打印 / PDF 导出。

## 接入入口

- React：`@wasmoffice/react/xlsx`（`XlsxEditor` / `mountEditor`）
- 无框架 Web：`@wasmoffice/xlsx/web`
- 无头 Worker：`@wasmoffice/xlsx/headless`（`XlsxWorkerSession`）
- Node.js：`@wasmoffice/node`（`Xlsx`）

体验实时重算：[SaaS 季度财务模型](/zh/examples/xlsx/financial-model/) · [区域季度销售达成分析](/zh/examples/xlsx/sales-analysis/)。

## 当前边界

- 不支持 VBA 宏执行；旧版 `.xls` / `.xlsb` 文件支持通过按需 `legacy-import.wasm`（P42）尽力导入。
- 超大稀疏工作表的局部编辑与流式保存（P25）、批量自定义 UDF（P43）及实时行列/公式协作（P48）均已实现。
