import type {
  DrawCommand,
  DrawingRegion,
} from "@open-document/wasm/abi/drawing";
import type { PptxCommand } from "./pptx-command.js";
import type { PptxLayout } from "./pptx-output.js";

export type CompactLayoutRequest = Extract<
  PptxCommand,
  { operation: "layoutPptx" }
> & { compactImageRows: true };

type Image = Extract<DrawCommand, { op: "image" }>;
type ImageRow = { op: "imageRow"; first: Image; xs: number[] };
type WireRegion = Omit<DrawingRegion, "commands"> & {
  commands: (DrawCommand | ImageRow)[];
};
export type WorkerLayout =
  | PptxLayout
  | (Omit<PptxLayout, "regions"> & {
      imageRows: true;
      regions: WireRegion[];
    });

export function unpackLayoutRows(layout: WorkerLayout): PptxLayout {
  if (!("imageRows" in layout)) return layout;
  const { imageRows: _marker, regions, ...header } = layout;
  return {
    ...header,
    regions: regions.map((region) => {
      const commands: DrawCommand[] = [];
      for (const command of region.commands) {
        if (command.op !== "imageRow") {
          commands.push(command);
          continue;
        }
        const { first, xs } = command;
        commands.push(first);
        for (const x of xs)
          commands.push({ ...first, image: { ...first.image, x } });
      }
      return { ...region, commands };
    }),
  };
}
