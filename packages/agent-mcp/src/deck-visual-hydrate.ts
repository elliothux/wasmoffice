import { readFile } from "node:fs/promises";
import path from "node:path";
import { AgentError, type DeckStyle } from "@wasmoffice/agent-core";
import type { ResourceLibrary } from "./resource-library.js";
import { rasterizeSvgToPng, sanitizeSvgMarkup } from "./svg-raster.js";
import type { WorkspaceGuard } from "./workspace.js";

const svgEncoder = new TextEncoder();

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function resolveColorHex(
  token: string | undefined,
  style: DeckStyle | null,
): string | undefined {
  if (!token) return undefined;
  const trimmed = token.trim();
  if (!trimmed) return undefined;
  const mapped = style?.colors[trimmed] ?? trimmed;
  return /^#?[0-9a-f]{3}(?:[0-9a-f]{3})?$/i.test(mapped) ? mapped : undefined;
}

export interface HydrateVisualDeps {
  readonly resources: ResourceLibrary;
  readonly workspace: WorkspaceGuard;
  readonly style: DeckStyle | null;
  readonly signal?: AbortSignal | undefined;
}

/**
 * Expand `type: "icon"` elements and hydrate `image.{icon,svg,svgPath}` into
 * high-DPI transparent PNG bytes before `DeckSessionManager` validates the page.
 */
export async function hydrateVisualElements(
  rawElements: readonly unknown[],
  deps: HydrateVisualDeps,
): Promise<unknown[]> {
  const out: unknown[] = [];
  for (const item of rawElements) {
    if (!isRecord(item)) {
      out.push(item);
      continue;
    }

    if (
      (item.type === "row" || item.type === "column") &&
      Array.isArray(item.children)
    ) {
      out.push({
        ...item,
        children: await hydrateVisualElements(item.children, deps),
      });
      continue;
    }

    if (item.type === "icon" && typeof item.icon === "string") {
      const x = typeof item.x === "number" ? item.x : 0;
      const y = typeof item.y === "number" ? item.y : 0;
      const w = typeof item.w === "number" ? item.w : 40;
      const h = typeof item.h === "number" ? item.h : 40;
      const hasBadge =
        typeof item.badgeFill === "string" &&
        item.badgeFill.length > 0 &&
        item.badgeFill !== "none";
      const minDim = Math.max(8, Math.min(w, h));
      const pad = hasBadge
        ? typeof item.badgePadding === "number" &&
          Number.isFinite(item.badgePadding)
          ? Math.max(0, Math.min(minDim * 0.4, item.badgePadding))
          : Math.round(minDim * 0.2)
        : 0;
      const innerX = x + pad;
      const innerY = y + pad;
      const innerW = Math.max(8, w - pad * 2);
      const innerH = Math.max(8, h - pad * 2);
      const color = resolveColorHex(
        typeof item.color === "string" ? item.color : undefined,
        deps.style,
      );
      const sizePx = Math.max(
        96,
        Math.min(1024, Math.round(Math.max(innerW, innerH) * 3)),
      );
      const iconAsset = deps.resources.readSvg(item.icon, color);
      const svgBytes = svgEncoder.encode(iconAsset.svg);
      const pngBytes = await rasterizeSvgToPng(iconAsset.svg, {
        width: sizePx,
        height: sizePx,
        signal: deps.signal,
      });

      if (hasBadge) {
        const badgeShape: Record<string, unknown> = {
          type: "shape",
          shape: "roundRect",
          x,
          y,
          w,
          h,
          fill: item.badgeFill,
          radiusPx:
            typeof item.badgeRadiusPx === "number"
              ? item.badgeRadiusPx
              : Math.round(minDim * 0.25),
          role: typeof item.role === "string" ? item.role : "decor",
        };
        if (typeof item.id === "string") badgeShape.id = `${item.id}__badge`;
        if (item.badgeStroke !== undefined) {
          badgeShape.stroke = item.badgeStroke;
        }
        if (item.redacted === true) badgeShape.redacted = true;
        if (item.hiddenTainted === true) badgeShape.hiddenTainted = true;
        out.push(badgeShape);
      }

      const imageEl: Record<string, unknown> = {
        type: "image",
        x: innerX,
        y: innerY,
        w: innerW,
        h: innerH,
        bytes: pngBytes,
        svgBytes,
        alt: item.icon,
      };
      if (typeof item.id === "string") imageEl.id = item.id;
      if (typeof item.opacity === "number") imageEl.opacity = item.opacity;
      if (item.redacted === true) imageEl.redacted = true;
      if (item.hiddenTainted === true) imageEl.hiddenTainted = true;
      out.push(imageEl);
      continue;
    }

    if (
      item.type === "image" &&
      item.bytes === undefined &&
      item.dataUrl === undefined
    ) {
      const w = typeof item.w === "number" ? item.w : 120;
      const h = typeof item.h === "number" ? item.h : 120;
      if (typeof item.icon === "string" && item.icon.trim().length > 0) {
        const color = resolveColorHex(
          typeof item.iconColor === "string" ? item.iconColor : undefined,
          deps.style,
        );
        const sizePx = Math.max(
          96,
          Math.min(1024, Math.round(Math.max(w, h) * 3)),
        );
        const iconAsset = deps.resources.readSvg(item.icon, color);
        const svgBytes = svgEncoder.encode(iconAsset.svg);
        const pngBytes = await rasterizeSvgToPng(iconAsset.svg, {
          width: sizePx,
          height: sizePx,
          signal: deps.signal,
        });
        const { icon: _icon, iconColor: _color, ...rest } = item;
        void _icon;
        void _color;
        out.push({
          ...rest,
          bytes: pngBytes,
          svgBytes,
          alt: typeof item.alt === "string" ? item.alt : item.icon,
        });
        continue;
      }
      if (typeof item.svg === "string" && item.svg.trim().length > 0) {
        const targetW = Math.max(64, Math.min(1920, Math.round(w * 2)));
        const targetH = Math.max(64, Math.min(1080, Math.round(h * 2)));
        const sanitizedSvg = sanitizeSvgMarkup(item.svg);
        const svgBytes = svgEncoder.encode(sanitizedSvg);
        const pngBytes = await rasterizeSvgToPng(sanitizedSvg, {
          width: targetW,
          height: targetH,
          signal: deps.signal,
        });
        const { svg: _svg, ...rest } = item;
        void _svg;
        out.push({ ...rest, bytes: pngBytes, svgBytes });
        continue;
      }
      if (typeof item.svgPath === "string" && item.svgPath.trim().length > 0) {
        const resolved = await deps.workspace.resolveReadPath(item.svgPath);
        const ext = path.extname(resolved).toLowerCase();
        if (ext === ".svg") {
          const svgText = await readFile(resolved, "utf8");
          const targetW = Math.max(64, Math.min(1920, Math.round(w * 2)));
          const targetH = Math.max(64, Math.min(1080, Math.round(h * 2)));
          const sanitizedSvg = sanitizeSvgMarkup(svgText);
          const svgBytes = svgEncoder.encode(sanitizedSvg);
          const pngBytes = await rasterizeSvgToPng(sanitizedSvg, {
            width: targetW,
            height: targetH,
            signal: deps.signal,
          });
          const { svgPath: _path, ...rest } = item;
          void _path;
          out.push({ ...rest, bytes: pngBytes, svgBytes });
          continue;
        }
        if (
          ext === ".png" ||
          ext === ".jpg" ||
          ext === ".jpeg" ||
          ext === ".gif"
        ) {
          const rawBytes = new Uint8Array(await readFile(resolved));
          const { svgPath: _path, ...rest } = item;
          void _path;
          out.push({ ...rest, bytes: rawBytes });
          continue;
        }
        throw new AgentError(
          "INVALID_INPUT",
          `Unsupported image/SVG file extension: ${item.svgPath}`,
        );
      }
    }

    out.push(item);
  }
  return out;
}
