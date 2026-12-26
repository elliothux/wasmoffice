import { existsSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { gunzipSync } from "node:zlib";
import { AgentError } from "@wasmoffice/agent-core";
import { defaultSkillsDir } from "./skills-fs.js";
import { rasterizeSvgToPng, sanitizeSvgMarkup } from "./svg-raster.js";

export type ResourceRegistryId = "kubai" | "kubai-soft" | "outline";

export interface ResourceMetadata {
  readonly handle: string;
  readonly registry: ResourceRegistryId;
  readonly name: string;
  readonly category: string;
  readonly tags: readonly string[];
  readonly base?: string | undefined;
  readonly badge?: string | undefined;
  readonly colorEditable: true;
}

export interface ResourceRegistrySummary {
  readonly id: ResourceRegistryId;
  readonly description: string;
  readonly count: number;
  readonly categories: readonly string[];
}

export interface ResourceFindOptions {
  readonly query?: string | undefined;
  readonly category?: string | undefined;
  readonly registry?: ResourceRegistryId | undefined;
  readonly limit?: number | undefined;
}

export interface ResourceReadResult {
  readonly handle: string;
  readonly registry: ResourceRegistryId;
  readonly name: string;
  readonly category: string;
  readonly svg: string;
}

export interface ResourceLibraryOptions {
  readonly kubaiArchivePath?: string | undefined;
  readonly skillsDir?: string | undefined;
}

interface KubaiIconJsonEntry {
  readonly name: string;
  readonly category?: string;
  readonly tags?: readonly string[];
  readonly base?: string;
  readonly badge?: string;
}

interface IndexedArchive {
  readonly entries: Map<string, ResourceMetadata>;
  readonly svgs: Map<string, string>;
  readonly categories: readonly string[];
  readonly counts: Record<ResourceRegistryId, number>;
}

const ZH_ALIASES: readonly {
  readonly terms: readonly string[];
  readonly en: readonly string[];
}[] = [
  {
    terms: ["图表", "统计", "数据", "柱状", "折线", "饼图"],
    en: ["chart", "bar", "graph", "analytics"],
  },
  {
    terms: ["增长", "趋势", "上升", "营收", "业绩"],
    en: ["trending", "growth", "arrow", "up"],
  },
  {
    terms: ["安全", "防护", "合规", "隐私", "加密", "锁"],
    en: ["shield", "lock", "security", "key"],
  },
  {
    terms: ["火箭", "启动", "发布", "上线", "加速"],
    en: ["rocket", "launch", "zap", "play"],
  },
  {
    terms: ["团队", "用户", "人员", "协作", "客户", "组织"],
    en: ["users", "user", "people", "team"],
  },
  {
    terms: ["芯片", "架构", "算力", "系统", "内核"],
    en: ["cpu", "server", "layers", "database"],
  },
  {
    terms: ["智能", "ai", "大模型", "魔法", "亮点"],
    en: ["sparkles", "brain", "bot", "cpu"],
  },
  {
    terms: ["速度", "性能", "闪电", "高效", "实时"],
    en: ["zap", "gauge", "activity", "timer"],
  },
  {
    terms: ["目标", "指标", "聚焦", "核心", "kpi"],
    en: ["target", "crosshair", "flag", "award"],
  },
  {
    terms: ["时间", "进度", "路线", "里程碑", "计划", "周期"],
    en: ["clock", "calendar", "timeline", "milestone"],
  },
  {
    terms: ["全球", "网络", "国际", "生态", "连接"],
    en: ["globe", "network", "world", "wifi"],
  },
  {
    terms: ["文档", "文件", "报告", "合同", "表格", "演示"],
    en: ["file", "document", "presentation", "spreadsheet"],
  },
  {
    terms: ["云", "部署", "服务", "托管"],
    en: ["cloud", "server", "upload", "download"],
  },
  {
    terms: ["代码", "开发", "编程", "工程", "接口"],
    en: ["code", "terminal", "git", "wrench"],
  },
  {
    terms: ["设置", "工具", "配置", "运维"],
    en: ["cog", "settings", "wrench", "sliders"],
  },
  {
    terms: ["流程", "层级", "模块", "步骤"],
    en: ["layers", "workflow", "git", "blocks"],
  },
  {
    terms: ["奖励", "荣誉", "成就", "质量", "优势"],
    en: ["award", "trophy", "medal", "star"],
  },
  {
    terms: ["完成", "验证", "勾选", "成功", "通过"],
    en: ["check", "circle", "verified", "done"],
  },
  {
    terms: ["警告", "风险", "问题", "异常"],
    en: ["alert", "warning", "triangle", "bug"],
  },
  {
    terms: ["资金", "成本", "价格", "财务", "收入", "利润"],
    en: ["coins", "wallet", "dollar", "banknote"],
  },
  {
    terms: ["搜索", "查询", "发现", "探索", "指南"],
    en: ["search", "compass", "telescope", "eye"],
  },
  {
    terms: ["创意", "灵感", "洞察", "思路", "方案"],
    en: ["bulb", "lightbulb", "sparkles", "idea"],
  },
];

const OUTLINE_TAGS: Readonly<Record<string, readonly string[]>> = {
  "arrow-right": ["arrow", "next", "direction", "flow", "step"],
  award: ["award", "trophy", "quality", "achievement", "winner"],
  "chart-bar": ["chart", "bar", "analytics", "metrics", "data", "kpi"],
  "check-circle": ["check", "done", "verified", "success", "complete"],
  clock: ["clock", "time", "schedule", "timeline", "roadmap"],
  compass: ["compass", "strategy", "direction", "explore", "guide"],
  cpu: ["cpu", "compute", "architecture", "chip", "engine", "ai"],
  database: ["database", "storage", "data", "schema", "sql"],
  globe: ["globe", "global", "web", "network", "world"],
  layers: ["layers", "stack", "platform", "modules", "architecture"],
  shield: ["shield", "security", "privacy", "trust", "protection"],
  sparkles: ["sparkles", "ai", "magic", "highlight", "new"],
  target: ["target", "goal", "kpi", "focus", "objective"],
  "trending-up": ["trending", "growth", "revenue", "increase", "chart"],
  users: ["users", "team", "people", "collaboration", "customers"],
  zap: ["zap", "fast", "speed", "performance", "power", "realtime"],
};

function readTarString(buf: Buffer, offset: number, length: number): string {
  const slice = buf.subarray(offset, offset + length);
  const zeroIdx = slice.indexOf(0);
  return slice
    .subarray(0, zeroIdx >= 0 ? zeroIdx : length)
    .toString("utf8")
    .trim();
}

function parseTarFiles(tgzBytes: Buffer): Map<string, Buffer> {
  const tar = gunzipSync(tgzBytes);
  const files = new Map<string, Buffer>();
  let offset = 0;
  let paxPath: string | null = null;
  let gnuLongPath: string | null = null;

  while (offset + 512 <= tar.length) {
    const header = tar.subarray(offset, offset + 512);
    let empty = true;
    for (let i = 0; i < 512; i += 1) {
      if (header[i] !== 0) {
        empty = false;
        break;
      }
    }
    if (empty) break;

    const nameField = readTarString(header, 0, 100);
    const sizeOctal = readTarString(header, 124, 12).replaceAll(/\s+/g, "");
    const size = sizeOctal.length > 0 ? Number.parseInt(sizeOctal, 8) : 0;
    const typeFlag =
      header[156] === 0 ? "0" : String.fromCharCode(header[156]!);
    const prefix = readTarString(header, 345, 155);
    const dataStart = offset + 512;
    const dataEnd = dataStart + (Number.isFinite(size) && size > 0 ? size : 0);
    const paddedEnd = dataStart + Math.ceil((size > 0 ? size : 0) / 512) * 512;
    if (dataEnd > tar.length) break;

    if (typeFlag === "x") {
      const pax = tar.subarray(dataStart, dataEnd).toString("utf8");
      const m = /\d+ path=([^\n]+)\n/.exec(pax);
      if (m?.[1]) paxPath = m[1];
    } else if (typeFlag === "L") {
      gnuLongPath = readTarString(tar, dataStart, size);
    } else if (typeFlag === "0") {
      const fullPath =
        paxPath ??
        gnuLongPath ??
        (prefix.length > 0 ? `${prefix}/${nameField}` : nameField);
      files.set(fullPath, tar.subarray(dataStart, dataEnd));
      paxPath = null;
      gnuLongPath = null;
    } else if (typeFlag !== "g") {
      paxPath = null;
      gnuLongPath = null;
    }
    offset = paddedEnd;
  }
  return files;
}

function defaultKubaiArchivePath(): string | undefined {
  const thisDir = path.dirname(fileURLToPath(import.meta.url));
  const candidates = [
    path.resolve(
      thisDir,
      "../../../references/kubai-icons/kubai-icons-static-0.5.1.tgz",
    ),
    path.resolve(
      thisDir,
      "../../references/kubai-icons/kubai-icons-static-0.5.1.tgz",
    ),
    path.resolve(
      process.cwd(),
      "references/kubai-icons/kubai-icons-static-0.5.1.tgz",
    ),
    path.resolve(
      process.cwd(),
      "../references/kubai-icons/kubai-icons-static-0.5.1.tgz",
    ),
  ];
  return candidates.find((p) => existsSync(p));
}

function normalizeHex6(raw: string): string {
  const trimmed = raw.trim().replace(/^#/, "");
  if (/^[0-9a-f]{3}$/i.test(trimmed)) {
    return trimmed
      .split("")
      .map((ch) => ch + ch)
      .join("")
      .toUpperCase();
  }
  if (/^[0-9a-f]{6}$/i.test(trimmed)) return trimmed.toUpperCase();
  throw new AgentError(
    "INVALID_INPUT",
    `Invalid icon color "${raw}". Expected #RRGGBB hex.`,
  );
}

function hexToHsl(hex6: string): { h: number; s: number; l: number } {
  const r = Number.parseInt(hex6.slice(0, 2), 16) / 255;
  const g = Number.parseInt(hex6.slice(2, 4), 16) / 255;
  const b = Number.parseInt(hex6.slice(4, 6), 16) / 255;
  const max = Math.max(r, g, b);
  const min = Math.min(r, g, b);
  const l = (max + min) / 2;
  if (max === min) return { h: 0, s: 0, l };
  const d = max - min;
  const s = l > 0.5 ? d / (2 - max - min) : d / (max + min);
  let h = 0;
  if (max === r) h = (g - b) / d + (g < b ? 6 : 0);
  else if (max === g) h = (b - r) / d + 2;
  else h = (r - g) / d + 4;
  return { h: h / 6, s, l };
}

function hslToHex(h: number, s: number, l: number): string {
  const hue2rgb = (p: number, q: number, t: number): number => {
    let u = t;
    if (u < 0) u += 1;
    if (u > 1) u -= 1;
    if (u < 1 / 6) return p + (q - p) * 6 * u;
    if (u < 1 / 2) return q;
    if (u < 2 / 3) return p + (q - p) * (2 / 3 - u) * 6;
    return p;
  };
  const cl = Math.max(0, Math.min(1, l));
  const cs = Math.max(0, Math.min(1, s));
  let r: number;
  let g: number;
  let b: number;
  if (cs === 0) {
    r = cl;
    g = cl;
    b = cl;
  } else {
    const q = cl < 0.5 ? cl * (1 + cs) : cl + cs - cl * cs;
    const p = 2 * cl - q;
    r = hue2rgb(p, q, h + 1 / 3);
    g = hue2rgb(p, q, h);
    b = hue2rgb(p, q, h - 1 / 3);
  }
  const toByte = (v: number) =>
    Math.round(v * 255)
      .toString(16)
      .padStart(2, "0")
      .toUpperCase();
  return `#${toByte(r)}${toByte(g)}${toByte(b)}`;
}

/** Recolor an outline or Kubai multi-tone SVG to match a slide palette hex color. */
export function tintSvg(
  svg: string,
  registry: ResourceRegistryId,
  color: string,
): string {
  const hex6 = normalizeHex6(color);
  if (registry === "outline") {
    return svg
      .replaceAll(/currentColor/gi, `#${hex6}`)
      .replaceAll(/stroke="#000(?:000)?"/gi, `stroke="#${hex6}"`);
  }
  const { h, s, l } = hexToHsl(hex6);
  const stopMap: Readonly<Record<string, string>> = {
    "#5393FF": `#${hex6}`,
    "#7FAEFF": hslToHex(h, s * 0.92, Math.min(0.82, l + 0.1)),
    "#93BBFF": hslToHex(h, s * 0.88, Math.min(0.87, l + 0.16)),
    "#ADCBFF": hslToHex(h, s * 0.82, Math.min(0.91, l + 0.24)),
    "#CCDFFF": hslToHex(h, s * 0.72, Math.min(0.95, l + 0.32)),
  };
  let tinted = svg;
  for (const [src, dest] of Object.entries(stopMap)) {
    tinted = tinted.replaceAll(new RegExp(src, "gi"), dest);
  }
  const rNorm = (Number.parseInt(hex6.slice(0, 2), 16) / 255).toFixed(4);
  const gNorm = (Number.parseInt(hex6.slice(2, 4), 16) / 255).toFixed(4);
  const bNorm = (Number.parseInt(hex6.slice(4, 6), 16) / 255).toFixed(4);
  return tinted.replaceAll(
    /0\.5412 0 0 0 0 0\.7137 0 0 0 0 1/g,
    `${rNorm} 0 0 0 0 ${gNorm} 0 0 0 0 ${bNorm}`,
  );
}

const EN_DOMAIN_SYNONYMS: readonly {
  readonly terms: readonly string[];
  readonly en: readonly string[];
}[] = [
  { terms: ["pdf"], en: ["file-text", "file", "book", "document"] },
  { terms: ["docx", "word"], en: ["file-text", "document", "file"] },
  {
    terms: ["xlsx", "excel", "sheet"],
    en: ["file-spreadsheet", "table", "grid"],
  },
  {
    terms: ["pptx", "slide", "deck"],
    en: ["presentation", "layout", "monitor"],
  },
  {
    terms: ["wasm", "webassembly", "kernel", "engine"],
    en: ["cpu", "layers", "box", "zap"],
  },
  {
    terms: ["github", "git", "repo", "opensource"],
    en: ["git-branch", "code", "terminal", "globe"],
  },
  {
    terms: ["sdk", "npm", "package", "module"],
    en: ["package", "box", "layers", "blocks"],
  },
  {
    terms: ["agent", "mcp", "llm"],
    en: ["sparkles", "bot", "cpu", "workflow"],
  },
  {
    terms: ["crdt", "collab", "sync", "realtime"],
    en: ["users", "refresh", "share", "network"],
  },
  {
    terms: ["browser", "chrome", "web"],
    en: ["globe", "monitor", "layout", "window"],
  },
  { terms: ["node", "cli", "shell"], en: ["terminal", "server", "code"] },
];

function expandSearchTokens(rawQuery: string): string[] {
  const lower = rawQuery.trim().toLowerCase();
  if (!lower) return [];
  const tokens = new Set<string>(
    lower.split(/[\s,;/|_-]+/).filter((t) => t.length > 0),
  );
  for (const group of ZH_ALIASES) {
    if (group.terms.some((term) => lower.includes(term))) {
      for (const en of group.en) tokens.add(en);
    }
  }
  for (const group of EN_DOMAIN_SYNONYMS) {
    if (group.terms.some((term) => tokens.has(term) || lower.includes(term))) {
      for (const en of group.en) tokens.add(en);
    }
  }
  return [...tokens];
}

/**
 * Offline bundled icon library indexing Kubai Icons (2,916 default + 2,916 soft)
 * and the 16 monochrome slide outline icons.
 */
export class ResourceLibrary {
  private readonly kubaiArchivePath: string | undefined;
  private readonly skillsDir: string;
  private index: IndexedArchive | null = null;

  constructor(options: ResourceLibraryOptions = {}) {
    this.kubaiArchivePath =
      options.kubaiArchivePath ?? defaultKubaiArchivePath();
    this.skillsDir = options.skillsDir ?? defaultSkillsDir();
  }

  private ensureIndex(): IndexedArchive {
    if (this.index) return this.index;
    const entries = new Map<string, ResourceMetadata>();
    const svgs = new Map<string, string>();
    const categorySet = new Set<string>();
    const counts: Record<ResourceRegistryId, number> = {
      kubai: 0,
      "kubai-soft": 0,
      outline: 0,
    };

    if (this.kubaiArchivePath && existsSync(this.kubaiArchivePath)) {
      const tarFiles = parseTarFiles(readFileSync(this.kubaiArchivePath));
      const iconsJsonBuf = tarFiles.get("package/icons.json");
      const metaByName = new Map<string, KubaiIconJsonEntry>();
      if (iconsJsonBuf) {
        const parsed = JSON.parse(
          iconsJsonBuf.toString("utf8"),
        ) as KubaiIconJsonEntry[];
        for (const item of parsed) {
          if (item && typeof item.name === "string") {
            metaByName.set(item.name, item);
            if (item.category) categorySet.add(item.category);
          }
        }
      }
      for (const [tarPath, buf] of tarFiles.entries()) {
        if (!tarPath.endsWith(".svg")) continue;
        let registry: ResourceRegistryId | null = null;
        let name = "";
        if (tarPath.startsWith("package/svg/")) {
          registry = "kubai";
          name = path.posix.basename(tarPath, ".svg");
        } else if (tarPath.startsWith("package/svg-soft/")) {
          registry = "kubai-soft";
          name = path.posix.basename(tarPath, ".svg");
        }
        if (!registry || !name) continue;
        const meta = metaByName.get(name);
        const handle = `${registry}:${name}`;
        entries.set(handle, {
          handle,
          registry,
          name,
          category: meta?.category ?? "general",
          tags: meta?.tags ? [...meta.tags] : [],
          ...(meta?.base !== undefined ? { base: meta.base } : {}),
          ...(meta?.badge !== undefined ? { badge: meta.badge } : {}),
          colorEditable: true,
        });
        svgs.set(handle, buf.toString("utf8"));
        counts[registry] += 1;
      }
    }

    const outlineDir = path.join(
      this.skillsDir,
      "wasmoffice-slides",
      "assets",
      "icons",
    );
    if (existsSync(outlineDir)) {
      for (const file of readdirSync(outlineDir).sort()) {
        if (!file.endsWith(".svg")) continue;
        const name = path.basename(file, ".svg");
        const handle = `outline:${name}`;
        entries.set(handle, {
          handle,
          registry: "outline",
          name,
          category: "outline",
          tags: OUTLINE_TAGS[name] ?? [name],
          colorEditable: true,
        });
        svgs.set(handle, readFileSync(path.join(outlineDir, file), "utf8"));
        counts.outline += 1;
        categorySet.add("outline");
      }
    }

    this.index = {
      entries,
      svgs,
      categories: [...categorySet].sort(),
      counts,
    };
    return this.index;
  }

  listRegistries(): readonly ResourceRegistrySummary[] {
    const idx = this.ensureIndex();
    const kubaiCategories = idx.categories.filter((c) => c !== "outline");
    return [
      {
        id: "kubai",
        description:
          "Kubai Icons default multi-tone SVG icons (gradients + soft highlight, tintable to any #RRGGBB theme color).",
        count: idx.counts.kubai,
        categories: kubaiCategories,
      },
      {
        id: "kubai-soft",
        description:
          "Kubai Icons soft style multi-tone SVG icons (subtle pastel tint, tintable to theme color).",
        count: idx.counts["kubai-soft"],
        categories: kubaiCategories,
      },
      {
        id: "outline",
        description:
          "Minimal 24x24 monochrome stroke outline icons bundled with wasmoffice-slides.",
        count: idx.counts.outline,
        categories: ["outline"],
      },
    ];
  }

  find(options: ResourceFindOptions = {}): readonly ResourceMetadata[] {
    const idx = this.ensureIndex();
    const limit = Math.max(1, Math.min(40, options.limit ?? 12));
    const tokens = expandSearchTokens(options.query ?? "");
    const category = options.category?.trim().toLowerCase();
    const registry = options.registry;

    const scored: { meta: ResourceMetadata; score: number }[] = [];
    for (const meta of idx.entries.values()) {
      if (registry && meta.registry !== registry) continue;
      if (category && meta.category.toLowerCase() !== category) continue;
      if (tokens.length === 0) {
        const defaultBoost = meta.registry === "kubai" ? 2 : 1;
        scored.push({ meta, score: defaultBoost });
        continue;
      }
      const nameLower = meta.name.toLowerCase();
      const catLower = meta.category.toLowerCase();
      const tagsLower = meta.tags.map((t) => t.toLowerCase());
      let score = 0;
      for (const tok of tokens) {
        if (nameLower === tok) score += 100;
        else if (nameLower.startsWith(`${tok}-`) || nameLower.startsWith(tok))
          score += 50;
        else if (nameLower.includes(tok)) score += 30;
        if (tagsLower.some((tag) => tag === tok)) score += 28;
        else if (tagsLower.some((tag) => tag.includes(tok))) score += 12;
        if (catLower === tok || catLower.includes(tok)) score += 14;
      }
      if (score > 0) {
        if (meta.registry === "kubai") score += 4;
        else if (meta.registry === "outline") score += 2;
        if (!meta.badge) score += 3;
        scored.push({ meta, score });
      }
    }

    scored.sort(
      (a, b) => b.score - a.score || a.meta.handle.localeCompare(b.meta.handle),
    );
    return scored.slice(0, limit).map((item) => item.meta);
  }

  readSvg(handle: string, color?: string): ResourceReadResult {
    const idx = this.ensureIndex();
    const normalized = handle.includes(":")
      ? handle.trim()
      : `kubai:${handle.trim()}`;
    const meta = idx.entries.get(normalized);
    const rawSvg = idx.svgs.get(normalized);
    if (!meta || rawSvg === undefined) {
      throw new AgentError(
        "INVALID_INPUT",
        `Unknown icon handle "${handle}". Call resources({ action: "find", query }) first.`,
      );
    }
    const rawSvgText = color ? tintSvg(rawSvg, meta.registry, color) : rawSvg;
    const svg = sanitizeSvgMarkup(rawSvgText);
    return {
      handle: meta.handle,
      registry: meta.registry,
      name: meta.name,
      category: meta.category,
      svg,
    };
  }

  async renderPng(
    handle: string,
    options: {
      readonly sizePx: number;
      readonly color?: string | undefined;
      readonly signal?: AbortSignal | undefined;
    },
  ): Promise<Uint8Array> {
    const item = this.readSvg(handle, options.color);
    return rasterizeSvgToPng(item.svg, {
      width: options.sizePx,
      height: options.sizePx,
      signal: options.signal,
    });
  }
}
