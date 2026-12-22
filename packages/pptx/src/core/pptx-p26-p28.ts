import type {
  ProtocolDecodePptxImageRequest,
  ProtocolExtractPptxBlocksRequest,
  ProtocolExtractPptxBlocksResult,
  ProtocolInspectPptxFullRequest,
  ProtocolPptxInspectFullResult,
  ProtocolPptxRenderTargetMeta,
  ProtocolRenderPptxTargetRequest,
  ProtocolSearchPptxStructuredRequest,
  ProtocolSearchPptxStructuredResult,
} from "./protocol.generated.js";

export interface PptxRuntime {
  call<T = unknown>(request: object): T;
  outputBytes(slot: number): Uint8Array;
  bytes?: (request: Record<string, unknown>) => Uint8Array;
}

export type PptxP26P28Command =
  | ({ operation: "inspectPptxFull" } & ProtocolInspectPptxFullRequest)
  | ({ operation: "renderPptxTarget" } & ProtocolRenderPptxTargetRequest)
  | ({ operation: "decodePptxImageRgba" } & ProtocolDecodePptxImageRequest)
  | ({ operation: "extractPptxBlocks" } & ProtocolExtractPptxBlocksRequest)
  | ({
      operation: "searchPptxStructured";
    } & ProtocolSearchPptxStructuredRequest);

export interface PptxRenderTargetResult {
  scene: Uint8Array;
  meta: ProtocolPptxRenderTargetMeta;
}

export interface PptxDecodeImageRgbaResult {
  width: number;
  height: number;
  bytes: Uint8Array;
}

interface RawRenderPptxTargetResult {
  readonly flatScene?: ArrayBuffer | undefined;
  readonly sceneSlot?: number | undefined;
  readonly meta: ProtocolPptxRenderTargetMeta;
}

interface RawDecodePptxImageRgbaResult {
  readonly width: number;
  readonly height: number;
  readonly bytes: number | Uint8Array;
}

export const pptxP26P28Commands = {
  inspectPptxFull(
    session: PptxRuntime,
    command?: ProtocolInspectPptxFullRequest,
  ): ProtocolPptxInspectFullResult {
    return session.call<ProtocolPptxInspectFullResult>({
      operation: "inspectPptxFull",
      ...command,
    });
  },
  renderPptxTarget(
    session: PptxRuntime,
    command: ProtocolRenderPptxTargetRequest,
  ): PptxRenderTargetResult {
    const raw = session.call<RawRenderPptxTargetResult>({
      operation: "renderPptxTarget",
      ...command,
    });
    const scene =
      raw.flatScene instanceof ArrayBuffer
        ? new Uint8Array(raw.flatScene)
        : typeof raw.sceneSlot === "number" && raw.sceneSlot >= 0
          ? session.outputBytes(raw.sceneSlot)
          : new Uint8Array();
    return { scene, meta: raw.meta };
  },
  decodePptxImageRgba(
    session: PptxRuntime,
    command: ProtocolDecodePptxImageRequest,
  ): PptxDecodeImageRgbaResult {
    const raw = session.call<RawDecodePptxImageRgbaResult>({
      operation: "decodePptxImageRgba",
      ...command,
    });
    const bytes =
      raw.bytes instanceof Uint8Array
        ? raw.bytes
        : session.outputBytes(raw.bytes);
    return { width: raw.width, height: raw.height, bytes };
  },
  extractPptxBlocks(
    session: PptxRuntime,
    command: ProtocolExtractPptxBlocksRequest,
  ): ProtocolExtractPptxBlocksResult {
    return session.call<ProtocolExtractPptxBlocksResult>({
      operation: "extractPptxBlocks",
      ...command,
    });
  },
  searchPptxStructured(
    session: PptxRuntime,
    command: ProtocolSearchPptxStructuredRequest,
  ): ProtocolSearchPptxStructuredResult {
    return session.call<ProtocolSearchPptxStructuredResult>({
      operation: "searchPptxStructured",
      ...command,
    });
  },
};
