import type { SurfaceBitmap } from "@open-document/web-core/image";

export type XlsxMediaRequest =
  | {
      operation: "prepareXlsxPictures";
      revision: number;
      sheets: string[];
      profile: Record<string, string>;
      known: [string, string][];
      print: boolean;
      imageScale?: number;
    }
  | { operation: "prepareXlsxUpload"; revision: number; bytes: Uint8Array };

export interface XlsxBitmaps {
  identities: [string, string][];
  bitmaps: SurfaceBitmap[];
  diagnostics?: string[];
}
