import { mkdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";
import { AgentError, type ToolExecutionResult } from "@wasmoffice/agent-core";
import type {
  ResourceLibrary,
  ResourceRegistryId,
} from "./resource-library.js";
import type { WorkspaceGuard } from "./workspace.js";

export interface ResourceToolRegistrationDeps {
  readonly workspace: WorkspaceGuard;
  readonly resources: ResourceLibrary;
  readonly registerIfMissing: (
    name: string,
    handler: (
      args: Readonly<Record<string, unknown>>,
      ctx: { readonly signal?: AbortSignal | undefined },
    ) => Promise<ToolExecutionResult>,
  ) => void;
}

/** Register the bundled icon/resource discovery and export tool (`resources`). */
export function registerResourceTool(deps: ResourceToolRegistrationDeps): void {
  const { workspace, resources, registerIfMissing } = deps;

  registerIfMissing("resources", async (args, ctx) => {
    const action = String(args.action);
    if (action === "registries") {
      return {
        data: {
          registries: resources.listRegistries(),
        },
      };
    }
    if (action === "find") {
      const registry =
        args.registry === "kubai" ||
        args.registry === "kubai-soft" ||
        args.registry === "outline"
          ? (args.registry as ResourceRegistryId)
          : undefined;
      const results = resources.find({
        query: typeof args.query === "string" ? args.query : undefined,
        category: typeof args.category === "string" ? args.category : undefined,
        registry,
        limit: typeof args.limit === "number" ? args.limit : undefined,
      });
      return {
        data: {
          count: results.length,
          results,
        },
      };
    }
    if (action === "read") {
      const handle = typeof args.handle === "string" ? args.handle : "";
      const color = typeof args.color === "string" ? args.color : undefined;
      const item = resources.readSvg(handle, color);
      return { data: item };
    }
    if (action === "export") {
      if (!workspace.allowWrites) {
        throw new AgentError(
          "FORBIDDEN",
          "Exporting resources requires workspace write permission",
        );
      }
      const handles = Array.isArray(args.handles)
        ? args.handles.map((h) => String(h))
        : typeof args.handle === "string"
          ? [args.handle]
          : [];
      if (handles.length === 0) {
        throw new AgentError(
          "INVALID_INPUT",
          'resources action="export" requires "handles" or "handle"',
        );
      }
      const outputFormat = args.outputFormat === "png" ? "png" : "svg";
      const color = typeof args.color === "string" ? args.color : undefined;
      const sizePx = typeof args.sizePx === "number" ? args.sizePx : 192;
      const outDir =
        typeof args.outDir === "string" && args.outDir.trim().length > 0
          ? args.outDir.trim()
          : ".temp/resources";
      const exported: Array<{ handle: string; path: string; bytes: number }> =
        [];
      for (const handle of handles) {
        const meta = resources.readSvg(handle, color);
        const fileName = `${meta.registry}-${meta.name}.${outputFormat}`;
        const candidate = join(workspace.rootDir, outDir, fileName);
        const resolved = await workspace.resolveWritePath(candidate);
        await mkdir(dirname(resolved), { recursive: true });
        if (outputFormat === "png") {
          const png = await resources.renderPng(handle, {
            sizePx,
            color,
            signal: ctx.signal,
          });
          await writeFile(resolved, png);
          exported.push({
            handle: meta.handle,
            path: resolved,
            bytes: png.byteLength,
          });
        } else {
          const buf = Buffer.from(meta.svg, "utf8");
          await writeFile(resolved, buf);
          exported.push({
            handle: meta.handle,
            path: resolved,
            bytes: buf.byteLength,
          });
        }
      }
      return { data: { outputFormat, outDir, exported } };
    }
    throw new AgentError(
      "INVALID_INPUT",
      `Unsupported resources action: "${action}"`,
    );
  });
}
