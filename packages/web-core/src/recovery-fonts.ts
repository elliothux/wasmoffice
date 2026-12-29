import type {
  FontPolicyBudgetOverrides,
  FontPolicyControlRequest,
  FontSnapshotControlResult,
  FontSnapshotFaceRecord,
} from "@wasmoffice/wasm/abi/session";
import type { SetFontPolicyControl, WorkerControl } from "./protocol.js";
import type { SavedFontCatalogRecord } from "./recovery-storage.js";

export type RecoveryFontEntry = Extract<WorkerControl, { operation: "font" }>;

function isPlainObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function parsePolicyBudget(
  raw: unknown,
): FontPolicyBudgetOverrides | undefined {
  if (!isPlainObject(raw)) return undefined;
  const pick = (key: keyof FontPolicyBudgetOverrides): number | undefined => {
    const val = raw[key];
    return typeof val === "number" && Number.isSafeInteger(val) && val > 0
      ? val
      : undefined;
  };
  const maxActiveFacesPerDoc = pick("maxActiveFacesPerDoc");
  const maxResidentBytes = pick("maxResidentBytes");
  const maxSingleFileBytes = pick("maxSingleFileBytes");
  const maxDecompressedWoff2Bytes = pick("maxDecompressedWoff2Bytes");
  const maxInFlightDecodeBytes = pick("maxInFlightDecodeBytes");
  const maxCatalogFaces = pick("maxCatalogFaces");
  const maxBitmapPixels = pick("maxBitmapPixels");
  const maxBitmapBatchBytes = pick("maxBitmapBatchBytes");
  const maxConcurrentFetches = pick("maxConcurrentFetches");
  const maxFetchRoundsPerStage = pick("maxFetchRoundsPerStage");
  return {
    ...(maxActiveFacesPerDoc !== undefined ? { maxActiveFacesPerDoc } : {}),
    ...(maxResidentBytes !== undefined ? { maxResidentBytes } : {}),
    ...(maxSingleFileBytes !== undefined ? { maxSingleFileBytes } : {}),
    ...(maxDecompressedWoff2Bytes !== undefined
      ? { maxDecompressedWoff2Bytes }
      : {}),
    ...(maxInFlightDecodeBytes !== undefined ? { maxInFlightDecodeBytes } : {}),
    ...(maxCatalogFaces !== undefined ? { maxCatalogFaces } : {}),
    ...(maxBitmapPixels !== undefined ? { maxBitmapPixels } : {}),
    ...(maxBitmapBatchBytes !== undefined ? { maxBitmapBatchBytes } : {}),
    ...(maxConcurrentFetches !== undefined ? { maxConcurrentFetches } : {}),
    ...(maxFetchRoundsPerStage !== undefined ? { maxFetchRoundsPerStage } : {}),
  };
}

export function extractFontPolicyRequest(
  command: object,
): FontPolicyControlRequest {
  const raw = command as Record<string, unknown>;
  const mode = typeof raw.mode === "string" ? raw.mode : undefined;
  const allowSyntheticBold =
    typeof raw.allowSyntheticBold === "boolean"
      ? raw.allowSyntheticBold
      : undefined;
  const allowFallback =
    typeof raw.allowFallback === "boolean" ? raw.allowFallback : undefined;
  const allowedAliases =
    Array.isArray(raw.allowedAliases) &&
    raw.allowedAliases.every((item): item is string => typeof item === "string")
      ? raw.allowedAliases
      : undefined;
  const budget = parsePolicyBudget(raw.budget);
  return {
    ...(mode !== undefined ? { mode } : {}),
    ...(allowSyntheticBold !== undefined ? { allowSyntheticBold } : {}),
    ...(allowFallback !== undefined ? { allowFallback } : {}),
    ...(allowedAliases !== undefined ? { allowedAliases } : {}),
    ...(budget !== undefined ? { budget } : {}),
  };
}

export function cloneFontFaces(
  faces: readonly FontSnapshotFaceRecord[],
): readonly FontSnapshotFaceRecord[] {
  return Object.freeze(faces.map((face) => Object.freeze({ ...face })));
}

export function sameFaceSet(
  expected: readonly FontSnapshotFaceRecord[],
  actual: readonly FontSnapshotFaceRecord[],
): boolean {
  const actualByKey = new Map<string, string>();
  for (const face of actual) {
    actualByKey.set(
      `${face.identity}\0${face.face}\0${face.variation}`,
      face.sha256,
    );
  }
  for (const req of expected) {
    const key = `${req.identity}\0${req.face}\0${req.variation}`;
    if (actualByKey.get(key) !== req.sha256) return false;
  }
  return true;
}

/** Tracks font entries, catalogs, policy, and snapshot digests for Worker recovery. */
export class RecoveryFontState {
  fonts: RecoveryFontEntry[] = [];
  catalogs: SavedFontCatalogRecord[] = [];
  policy: FontPolicyControlRequest | undefined;
  snapshots: Record<string, readonly FontSnapshotFaceRecord[]> = {};
  lastSnapshot: FontSnapshotControlResult | undefined;

  recordCatalog(record: SavedFontCatalogRecord): void {
    const idx = this.catalogs.findIndex(
      (entry) => entry.sourceKey === record.sourceKey,
    );
    if (idx >= 0) {
      this.catalogs[idx] = record;
    } else {
      this.catalogs.push(record);
    }
    this.lastSnapshot = undefined;
  }

  recordPolicy(control: SetFontPolicyControl): void {
    const { operation: _op, ...policy } = control;
    this.policy = policy;
    this.lastSnapshot = undefined;
  }

  recordCommand(command: { operation: string }): void {
    if (
      command.operation === "font" &&
      "bytes" in command &&
      "identity" in command &&
      command.bytes instanceof Uint8Array &&
      typeof command.identity === "string"
    ) {
      this.fonts.push({
        operation: "font",
        bytes: new Uint8Array(command.bytes),
        identity: command.identity,
      });
      this.lastSnapshot = undefined;
      return;
    }
    if (
      command.operation === "setFontCatalog" &&
      "sourceKey" in command &&
      typeof command.sourceKey === "string" &&
      "kind" in command &&
      typeof command.kind === "string" &&
      "manifestJson" in command &&
      typeof command.manifestJson === "string"
    ) {
      const trust =
        "trust" in command && typeof command.trust === "string"
          ? command.trust
          : undefined;
      this.recordCatalog({
        sourceKey: command.sourceKey,
        kind: command.kind,
        ...(trust !== undefined ? { trust } : {}),
        manifestJson: command.manifestJson,
      });
      return;
    }
    if (command.operation === "setFontPolicy") {
      this.policy = extractFontPolicyRequest(command);
      this.lastSnapshot = undefined;
      return;
    }
    if (
      command.operation === "supplyFontResource" &&
      "status" in command &&
      command.status === "supplied"
    ) {
      this.lastSnapshot = undefined;
    }
  }

  recordSnapshot(snapshot: FontSnapshotControlResult | undefined): void {
    this.lastSnapshot = snapshot;
    if (snapshot) {
      this.snapshots[snapshot.snapshotId] = cloneFontFaces(
        snapshot.loadedFaces,
      );
    }
  }

  clear(): void {
    this.fonts = [];
    this.catalogs = [];
    this.policy = undefined;
    this.snapshots = {};
    this.lastSnapshot = undefined;
  }
}
