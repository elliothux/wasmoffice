import { integer } from "@wasmoffice/wasm/abi/validation";
import type { XlsxDrawingClipboard } from "./xlsx-drawing-clipboard.js";
import {
  type XlsxCharts,
  checkXlsxChartSettings,
  checkXlsxChartFrame,
  type XlsxChartSettings,
  type XlsxChartFrame,
} from "./xlsx-charts.js";
import {
  type XlsxShapes,
  checkXlsxShapeInsert,
  checkXlsxShapeSettings,
  type XlsxShapeKind,
  type XlsxShapeSettings,
} from "./xlsx-shapes.js";
import {
  checkXlsxDrawingFrame,
  type XlsxDrawingFrame,
} from "./xlsx-drawing-frame.js";
import { type XlsxQuery } from "./xlsx-query.js";
import {
  checkXlsxTimelineGesture,
  type XlsxTimelineGesture,
} from "./xlsx-timeline.js";
import { type XlsxAnalysisPreview } from "./xlsx-drawing-pointer.js";
import {
  checkXlsxSlicerGesture,
  type XlsxSlicerGesture,
} from "./xlsx-slicer.js";
import {
  type XlsxPictures,
  checkXlsxPictureSettings,
  type XlsxPictureSettings,
} from "./xlsx-pictures.js";
import type { XlsxRuntime } from "./xlsx-session.js";
import type { ImagePreparation } from "@wasmoffice/wasm/abi/drawing";
export const xlsxDrawingCommands = {
  rotateDrawingXlsx(
    session: XlsxRuntime,
    command: {
      revision: number;
      sheet: string;
      id: string;
      rotation: number;
    },
  ) {
    if (!integer(command.rotation, 0, 21599999))
      throw new Error("Invalid worksheet drawing rotation");
    return session.call<XlsxQuery>({
      ...command,
      operation: "rotateDrawingXlsx",
    });
  },
  chartSeriesAtXlsx(
    session: XlsxRuntime,
    {
      revision,
      layout,
      objectId,
      x,
      y,
    }: {
      revision: number;
      layout: number;
      objectId: string;
      x: number;
      y: number;
    },
  ) {
    if (
      !integer(revision, 0, 2147483647) ||
      !integer(layout, 0, 2147483647) ||
      typeof objectId !== "string" ||
      !objectId ||
      !Number.isFinite(x) ||
      !Number.isFinite(y)
    )
      throw new Error("Invalid worksheet chart point");
    return session.call<number | null>({
      operation: "chartSeriesAtXlsx",
      revision,
      layout,
      objectId,
      x,
      y,
    });
  },
  slicerGestureXlsx(
    session: XlsxRuntime,
    {
      revision,
      layout,
      id,
      gesture,
    }: {
      revision: number;
      layout: number;
      id: string;
      gesture: XlsxSlicerGesture;
    },
  ) {
    checkXlsxSlicerGesture(gesture);
    return session.call<XlsxAnalysisPreview>({
      operation: "slicerGestureXlsx",
      revision,
      layout,
      objectId: id,
      ...gesture,
    });
  },
  timelineGestureXlsx(
    session: XlsxRuntime,
    {
      revision,
      layout,
      id,
      gesture,
    }: {
      revision: number;
      layout: number;
      id: string;
      gesture: XlsxTimelineGesture;
    },
  ) {
    checkXlsxTimelineGesture(gesture);
    return session.call<XlsxAnalysisPreview>({
      operation: "timelineGestureXlsx",
      revision,
      layout,
      objectId: id,
      ...gesture,
    });
  },
  frameXlsxTimeline(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      frame,
    }: {
      revision: number;
      sheet: string;
      id: string;
      frame: XlsxDrawingFrame;
    },
  ): XlsxQuery {
    checkXlsxDrawingFrame(frame);
    return session.call<XlsxQuery>({
      operation: "frameXlsxTimeline",
      revision,
      sheet,
      objectId: id,
      frame,
    });
  },
  captureDrawingXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      objectId,
    }: {
      revision: number;
      sheet: string;
      objectId: string;
    },
  ) {
    return session.call<XlsxDrawingClipboard>({
      operation: "captureDrawingXlsx",
      revision,
      sheet,
      objectId,
    });
  },
  drawingFragmentImageXlsx(
    session: XlsxRuntime,
    { revision, fragment }: { revision: number; fragment: string },
  ): Uint8Array | null {
    const { bytes } = session.call<{ bytes: number | null }>({
      operation: "drawingFragmentImageXlsx",
      revision,
      fragment,
    });
    return bytes === null ? null : session.outputBytes(bytes);
  },
  pasteDrawingXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      fragment,
    }: {
      revision: number;
      sheet: string;
      fragment: string;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "pasteDrawingXlsx",
      revision,
      sheet,
      fragment,
    });
  },
  getXlsxChart(
    session: XlsxRuntime,
    { revision, sheet }: { revision: number; sheet: string },
  ) {
    return session.call<XlsxCharts>({
      operation: "getXlsxChart",
      revision,
      sheet,
    });
  },
  insertXlsxChart(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      settings,
      width,
      height,
    }: {
      revision: number;
      sheet: string;
      settings: XlsxChartSettings;
      width: number;
      height: number;
    },
  ): XlsxQuery {
    checkXlsxChartSettings(settings);
    return session.call<XlsxQuery>({
      operation: "insertXlsxChart",
      revision,
      sheet,
      settings,
      width,
      height,
    });
  },
  insertRangeXlsxChart(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      range,
      kind,
      title,
      width,
      height,
    }: {
      revision: number;
      sheet: string;
      range: string;
      kind: XlsxChartSettings["kind"];
      title: string;
      width: number;
      height: number;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "insertRangeXlsxChart",
      revision,
      sheet,
      range,
      kind,
      title,
      width,
      height,
    });
  },
  setXlsxChart(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      settings,
    }: {
      revision: number;
      sheet: string;
      id: string;
      settings: XlsxChartSettings;
    },
  ): XlsxQuery {
    checkXlsxChartSettings(settings);
    return session.call<XlsxQuery>({
      operation: "setXlsxChart",
      revision,
      sheet,
      id,
      settings,
    });
  },
  setXlsxChartColor(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      series,
      point,
      color,
    }: {
      revision: number;
      sheet: string;
      id: string;
      series: number;
      point: number | null;
      color: string | null;
    },
  ): XlsxQuery {
    if (
      !integer(series, 0, 0x7fffffff) ||
      (point !== null && !integer(point, 0, 0x7fffffff)) ||
      (color !== null &&
        (typeof color !== "string" ||
          color.length !== 6 ||
          !/^[0-9a-f]+$/i.test(color)))
    )
      throw new Error("Invalid worksheet chart color");
    return session.call<XlsxQuery>({
      operation: "setXlsxChartColor",
      revision,
      sheet,
      id,
      series,
      point,
      color,
    });
  },
  frameXlsxChart(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      settings,
    }: {
      revision: number;
      sheet: string;
      id: string;
      settings: XlsxChartFrame;
    },
  ): XlsxQuery {
    checkXlsxChartFrame(settings);
    return session.call<XlsxQuery>({
      operation: "frameXlsxChart",
      revision,
      sheet,
      id,
      settings,
    });
  },
  deleteXlsxChart(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
    }: {
      revision: number;
      sheet: string;
      id: string;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "deleteXlsxChart",
      revision,
      sheet,
      id,
    });
  },
  shapesXlsx(
    session: XlsxRuntime,
    { revision, sheet }: { revision: number; sheet: string },
  ) {
    return session.call<XlsxShapes>({
      operation: "shapesXlsx",
      revision,
      sheet,
    });
  },
  insertShapeXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      kind,
      width,
      height,
      text,
    }: {
      revision: number;
      sheet: string;
      kind: XlsxShapeKind;
      width: number;
      height: number;
      text: string;
    },
  ): XlsxQuery {
    checkXlsxShapeInsert(kind, width, height, text);
    return session.call<XlsxQuery>({
      operation: "insertShapeXlsx",
      revision,
      sheet,
      kind,
      width,
      height,
      text,
    });
  },
  setShapeXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      settings,
    }: {
      revision: number;
      sheet: string;
      id: string;
      settings: XlsxShapeSettings;
    },
  ): XlsxQuery {
    checkXlsxShapeSettings(settings);
    return session.call<XlsxQuery>({
      operation: "setShapeXlsx",
      revision,
      sheet,
      id,
      settings,
    });
  },
  deleteShapeXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
    }: {
      revision: number;
      sheet: string;
      id: string;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "deleteShapeXlsx",
      revision,
      sheet,
      id,
    });
  },
  picturesXlsx(
    session: XlsxRuntime,
    { revision, sheet }: { revision: number; sheet: string },
  ) {
    return session.call<XlsxPictures>({
      operation: "picturesXlsx",
      revision,
      sheet,
    });
  },
  pictureResourceXlsx(
    session: XlsxRuntime,
    {
      revision,
      bytes,
      preparePixels,
    }: { revision: number; bytes: Uint8Array; preparePixels?: true },
  ) {
    const { bytes: slot, ...resource } = session.call<{
      revision: number;
      key: string;
      width: number;
      height: number;
      allowTranspose?: true;
      bytes?: number;
    }>({
      operation: "pictureResourceXlsx",
      revision,
      bytes,
      ...(preparePixels ? { preparePixels } : {}),
    });
    return {
      ...resource,
      ...(slot === undefined ? {} : { bytes: session.outputBytes(slot) }),
    };
  },
  prepareImageXlsx(
    session: XlsxRuntime,
    {
      revision,
      key,
      encodedImages,
    }: { revision: number; key: string; encodedImages?: boolean },
  ): ImagePreparation {
    const image = session.call<ImagePreparation<number>>({
      operation: "prepareImageXlsx",
      revision,
      key,
      encodedImages,
    });
    return { ...image, bytes: session.outputBytes(image.bytes) };
  },
  imageXlsx(
    session: XlsxRuntime,
    {
      revision,
      key,
      width,
      height,
      bytes,
    }: {
      revision: number;
      key: string;
      width: number;
      height: number;
      bytes: Uint8Array;
    },
  ): string {
    return session.call<{ key: string }>({
      operation: "imageXlsx",
      revision,
      key,
      width,
      height,
      bytes,
    }).key;
  },
  insertPictureXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      width,
      height,
      bytes,
      name = "Picture",
      description = "",
    }: {
      revision: number;
      sheet: string;
      width: number;
      height: number;
      bytes: Uint8Array;
      name?: string | undefined;
      description?: string | undefined;
    },
  ): XlsxQuery {
    checkXlsxPictureSettings({
      anchor: "move",
      crop: [0, 0, 0, 0],
      x: 0,
      y: 0,
      width,
      height,
      name,
      description,
    });
    return session.call<XlsxQuery>({
      operation: "insertPictureXlsx",
      revision,
      sheet,
      width,
      height,
      bytes,
      name,
      description,
    });
  },
  replacePictureXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      bytes,
    }: {
      revision: number;
      sheet: string;
      id: string;
      bytes: Uint8Array;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "replacePictureXlsx",
      revision,
      sheet,
      id,
      bytes,
    });
  },
  setPictureXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
      settings,
    }: {
      revision: number;
      sheet: string;
      id: string;
      settings: XlsxPictureSettings;
    },
  ): XlsxQuery {
    checkXlsxPictureSettings(settings);
    return session.call<XlsxQuery>({
      operation: "setPictureXlsx",
      revision,
      sheet,
      id,
      settings,
    });
  },
  deletePictureXlsx(
    session: XlsxRuntime,
    {
      revision,
      sheet,
      id,
    }: {
      revision: number;
      sheet: string;
      id: string;
    },
  ): XlsxQuery {
    return session.call<XlsxQuery>({
      operation: "deletePictureXlsx",
      revision,
      sheet,
      id,
    });
  },
};
