import {
  tableStyleSettings,
  type XlsxTableStyle,
} from "../core/xlsx-tables.js";
import {
  createAnglePreview,
  type DrawingPreviewHost,
} from "./spreadsheet-angle-preview.js";
import { DocumentError } from "@open-document/wasm/abi/session";
import type { XlsxPivotSettings, XlsxViewport } from "../core/xlsx.js";
import type {
  XlsxClient,
  XlsxPicture,
  XlsxPictureSettings,
  XlsxShape,
  XlsxShapeKind,
  XlsxShapeSettings,
  XlsxChartSettings,
  XlsxChartFrame,
  XlsxSlicerSettings,
  XlsxDrawingFrame,
  XlsxTimelineSettings,
  XlsxThreadEdit,
} from "./xlsx.js";
import type { XlsxSheetEdit } from "../core/xlsx.js";
import type { SpreadsheetCanvas } from "./spreadsheet-canvas.js";

function chartRectAt(layout: XlsxViewport, id: string, x: number, y: number) {
  return layout.objects
    .find((object) => object.kind === "chart" && object.id === id)
    ?.regions.find(
      ({ clip }) =>
        x >= clip.x &&
        x < clip.x + clip.width &&
        y >= clip.y &&
        y < clip.y + clip.height,
    )?.rect;
}

/** Sheet structure and drawings use the host's draft barrier and ordered queue. */
export function createSpreadsheetObjects(
  client: XlsxClient,
  profile: Record<string, string>,
  surface: SpreadsheetCanvas,
  host: DrawingPreviewHost,
) {
  function readShapes() {
    const { revision, sheet } = host.state();
    return client.execute({
      operation: "shapesXlsx",
      revision,
      sheet,
      profile,
    });
  }
  function writeShape(id: string, settings: XlsxShapeSettings) {
    const { revision, sheet } = host.state();
    return client.execute({
      operation: "setShapeXlsx",
      revision,
      sheet,
      id,
      settings,
      profile,
    });
  }
  function setShape(
    id: string,
    settings: XlsxShapeSettings | ((current: XlsxShape) => XlsxShapeSettings),
  ): Promise<void> {
    const { sheet } = host.state();
    return host.change(
      async () => {
        const state = host.state();
        if (state.sheet !== sheet)
          throw new Error("Worksheet object target changed");
        if (typeof settings !== "function") return writeShape(id, settings);
        const catalog = await readShapes();
        const current = catalog.items.find((item) => item.id === id);
        if (!current) throw new Error("Worksheet drawing no longer exists");
        const next = settings(current);
        return next === current ? state : writeShape(id, next);
      },
      typeof settings !== "function",
      typeof settings === "function",
    );
  }
  return {
    anglePreview: createAnglePreview(client, profile, surface, host),
    pivots() {
      return host.read(() => {
        const { revision, sheet } = host.state();
        return client.execute({ operation: "pivotsXlsx", revision, sheet });
      });
    },
    slicers() {
      return host.read(() => {
        const { revision, sheet } = host.state();
        return client.execute({ operation: "slicersXlsx", revision, sheet });
      });
    },
    pivotPreview(settings: XlsxPivotSettings, part?: string) {
      return host.read(() =>
        client.execute({
          operation: "pivotPreviewXlsx",
          revision: host.state().revision,
          settings: settings,
          part: part,
        }),
      );
    },
    threads(cell?: string) {
      return host.read(() =>
        client.execute({
          operation: "threadsXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          cell: cell ?? host.state().selection.address.split(":")[0]!,
        }),
      );
    },
    editThread(change: XlsxThreadEdit): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "editThreadXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          change: change,
        }),
      );
    },
    timelines() {
      return host.read(() =>
        client.execute({
          operation: "timelinesXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
        }),
      );
    },
    insertTimeline(settings: XlsxTimelineSettings): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "insertXlsxTimeline",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
          profile: profile,
        }),
      );
    },
    insertSlicer(settings: XlsxSlicerSettings): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "insertXlsxSlicer",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
          profile: profile,
        }),
      );
    },
    setSlicerFrame(id: string, frame: XlsxDrawingFrame): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "frameXlsxSlicer",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          frame: frame,
          profile: profile,
        }),
      );
    },
    setTimelineFrame(id: string, frame: XlsxDrawingFrame): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "frameXlsxTimeline",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          frame: frame,
          profile: profile,
        }),
      );
    },
    setRotation(id: string, degrees: number, assertTarget?: () => void) {
      const { sheet } = host.state();
      const rotation = Math.round((degrees % 360) * 60000);
      return host.change(
        () => {
          assertTarget?.();
          return client.execute({
            operation: "rotateDrawingXlsx",
            id,
            sheet,
            revision: host.state().revision,
            rotation: (rotation + 21600000) % 21600000,
            profile,
          });
        },
        false,
        assertTarget !== undefined,
      );
    },
    async chartSeriesAt(id: string, clientX: number, clientY: number) {
      const { layout, scale } = host.view();
      if (!layout) return null;
      const canvas = surface.canvas.getBoundingClientRect();
      const x = (clientX - canvas.left) / scale;
      const y = (clientY - canvas.top) / scale;
      const rect = chartRectAt(layout, id, x, y);
      if (!rect) return null;
      return host.read(async () => {
        // Selecting the chart may repaint it before the click reaches the queue.
        const current = host.view();
        const grid = current.layout;
        if (
          !grid ||
          grid.sheet !== layout.sheet ||
          grid.revision !== layout.revision ||
          current.scale !== scale
        )
          return null;
        const shown = chartRectAt(grid, id, x, y);
        if (
          !shown ||
          shown.x !== rect.x ||
          shown.y !== rect.y ||
          shown.width !== rect.width ||
          shown.height !== rect.height
        )
          return null;
        try {
          return await client.execute({
            operation: "chartSeriesAtXlsx",
            revision: grid.revision,
            layout: grid.id,
            objectId: id,
            x,
            y,
          });
        } catch (error) {
          // A superseded viewport may already have been discarded by the worker.
          if (error instanceof DocumentError && error.code === "stale-layout")
            return null;
          throw error;
        }
      }, false);
    },
    charts() {
      return host.read(() =>
        client.execute({
          operation: "getXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          profile: profile,
        }),
      );
    },
    insertChart(
      settings: XlsxChartSettings,
      width: number,
      height: number,
    ): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "insertXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          settings: settings,
          width: width,
          height: height,
          profile: profile,
        }),
      );
    },
    insertChartRange(
      range: string,
      kind: XlsxChartSettings["kind"],
      title: string,
      width: number,
      height: number,
    ): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "insertRangeXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          range: range,
          kind: kind,
          title: title,
          width: width,
          height: height,
          profile: profile,
        }),
      );
    },
    setChart(id: string, settings: XlsxChartSettings): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "setXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          settings: settings,
          profile: profile,
        }),
      );
    },
    setChartColor(
      id: string,
      series: number,
      point: number | null,
      color: string | null,
      assertTarget?: () => void,
    ): Promise<void> {
      return host.change(() => {
        assertTarget?.();
        const { revision, sheet } = host.state();
        return client.execute({
          operation: "setXlsxChartColor",
          revision,
          sheet,
          id,
          series,
          point,
          color,
          profile,
        });
      }, false);
    },
    setChartFrame(id: string, settings: XlsxChartFrame): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "frameXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          settings: settings,
          profile: profile,
        }),
      );
    },
    deleteChart(id: string): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "deleteXlsxChart",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          profile: profile,
        }),
      );
    },
    shapes(commit = true) {
      return host.read(readShapes, commit);
    },
    insertShape(
      kind: XlsxShapeKind,
      width: number,
      height: number,
      text: string,
    ): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "insertShapeXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          kind: kind,
          width: width,
          height: height,
          text: text,
          profile: profile,
        }),
      );
    },
    setShape,
    setShapeAlignment(
      id: string,
      alignment:
        Pick<XlsxShapeSettings, "align"> | Pick<XlsxShapeSettings, "vertical">,
    ): Promise<void> {
      return setShape(id, (shape) => ({ ...shape, ...alignment }));
    },
    deleteShape(id: string): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "deleteShapeXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          profile: profile,
        }),
      );
    },
    select(
      range: string,
      sheet = host.state().sheet,
      focus: true | "reference" = true,
    ): Promise<void> {
      return host.change(
        () =>
          client.execute({
            operation: "selectXlsx",
            revision: host.state().revision,
            sheet,
            range,
          }),
        focus,
      );
    },

    setTableStyle(id: number, patch: Partial<XlsxTableStyle>): Promise<void> {
      const { sheet } = host.state();
      return host.change(
        async () => {
          const state = host.state();
          const table = state.tables.find((entry) => entry.id === id);
          if (state.sheet !== sheet || !table)
            throw new Error("Worksheet object target changed");
          if (table.readOnlyReason) throw new Error(table.readOnlyReason);
          return client.execute({
            operation: "editXlsxSheet",
            revision: state.revision,
            sheet,
            change: {
              action: "tableStyle",
              id,
              style: { ...tableStyleSettings(table), ...patch },
            },
          });
        },
        false,
        true,
      );
    },
    editSheet(
      change: XlsxSheetEdit,
      sheet?: string,
      { focusGrid = true } = {},
    ): Promise<void> {
      return host.change(
        () =>
          client.execute({
            operation: "editXlsxSheet",
            revision: host.state().revision,
            sheet: sheet ?? host.state().sheet,
            change,
          }),
        focusGrid,
      );
    },
    pictures(commit = true) {
      return host.read(
        () =>
          client.execute({
            operation: "picturesXlsx",
            revision: host.state().revision,
            sheet: host.state().sheet,
            profile: profile,
          }),
        commit,
      );
    },
    insertPicture(
      bytes: Uint8Array,
      width: number,
      height: number,
      name = "Picture",
      description = "",
    ): Promise<void> {
      return host.change(async () => {
        const state = host.state();
        await surface.addPicture(client, state.revision, bytes);
        return client.execute({
          operation: "insertPictureXlsx",
          revision: state.revision,
          sheet: state.sheet,
          width: width,
          height: height,
          bytes: bytes,
          profile: profile,
          name: name,
          description: description,
        });
      });
    },
    replacePicture(id: string, bytes: Uint8Array): Promise<void> {
      return host.change(async () => {
        const state = host.state();
        await surface.addPicture(client, state.revision, bytes);
        return client.execute({
          operation: "replacePictureXlsx",
          revision: state.revision,
          sheet: state.sheet,
          id: id,
          bytes: bytes,
          profile: profile,
        });
      });
    },
    setPicture(
      id: string,
      settings:
        XlsxPictureSettings | ((picture: XlsxPicture) => XlsxPictureSettings),
    ): Promise<void> {
      const { sheet } = host.state();
      return host.change(
        async () => {
          const state = host.state();
          if (state.sheet !== sheet) return state;
          let next: XlsxPictureSettings;
          if (typeof settings === "function") {
            // Resolve field edits in queue order, after any pending cell or picture edit.
            const catalog = await client.execute({
              operation: "picturesXlsx",
              revision: state.revision,
              sheet,
              profile,
            });
            const picture = catalog.items.find((item) => item.id === id);
            if (!picture) return state;
            next = settings(picture);
          } else {
            next = settings;
          }
          return client.execute({
            operation: "setPictureXlsx",
            revision: state.revision,
            sheet,
            id,
            settings: next,
            profile,
          });
        },
        typeof settings !== "function",
        typeof settings === "function",
      );
    },
    deletePicture(id: string): Promise<void> {
      return host.change(() =>
        client.execute({
          operation: "deletePictureXlsx",
          revision: host.state().revision,
          sheet: host.state().sheet,
          id: id,
          profile: profile,
        }),
      );
    },
  };
}
