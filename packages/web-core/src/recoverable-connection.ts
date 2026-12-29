import {
  DocumentError,
  isFontPendingResult,
  type CancelFontOperationControlResult,
  type FontCatalogControlResult,
  type FontSnapshotControlResult,
  type InputLimits,
  type SupplyFontResourceControlResult,
} from "@wasmoffice/wasm/abi/session";
import type { HttpRangeFile } from "@wasmoffice/wasm/range-source";
import type { Connection, FontControlOptions } from "./connection.js";
import {
  isFontControlBypassOp,
  isFontControlOp,
  type RequestOptions,
  type RecoveryPoint,
  type SetFontCatalogControl,
  type SetFontPolicyControl,
  type SupplyFontResourceControl,
} from "./protocol.js";
import type { SceneRasterClient } from "./raster-frame.js";
import { RecoveryFontState, sameFaceSet } from "./recovery-fonts.js";
import {
  isSource,
  readJournal,
  recoveryMode,
  stripEphemeralJournalFields,
} from "./recovery-journal.js";
import {
  checkpointInterval,
  packCheckpoint,
  type RecoveryCheckpoint,
} from "./recovery-checkpoint.js";
import {
  fingerprint,
  journalBytes,
  journalEntries,
  readRecoveryCopy,
  recoveryError,
  retainedJournalBytes,
  samePoint,
  validPoint,
  RecoveryStorage,
  type JournalEntry,
  type JournalHead,
  type RecoveryCopy,
  type RecoveryOperation,
} from "./recovery-storage.js";

export type RecoveryScope =
  | string
  | false
  | {
      readonly key: string;
      readonly maxTransactions?: number;
      readonly maxBytes?: number;
    };

export interface RecoveryOptions {
  format: "docx" | "xlsx" | "pptx" | "pdf";
  name: string;
  source?: Blob | Uint8Array | HttpRangeFile | undefined;
  scope?: RecoveryScope | undefined;
  signal: AbortSignal;
}

export interface RecoveryStatus {
  readonly unconfirmed: boolean;
  readonly savedRevision: number;
  readonly savedContentRevision: number;
  readonly blocked: boolean;
  readonly interrupted: boolean;
  readonly replayed?: boolean;
  readonly copy?: RecoveryCopy;
}

type Journal = { head: JournalHead; entries: JournalEntry[] };

export class RecoverableConnection<
  Operation extends RecoveryOperation,
  Limits extends InputLimits,
> {
  private source: Operation | undefined;
  private readonly fontState = new RecoveryFontState();
  private storage: RecoveryStorage | undefined;
  private stored: JournalHead | undefined;
  private journal: Journal | undefined;
  private point: RecoveryPoint | undefined;
  private staged: JournalEntry[] = [];
  private stagedBytes = 0;
  private pending: Promise<unknown> = Promise.resolve();
  private disposed = false;
  private unsafe = false;
  private fallback = false;
  private replayed = false;
  private replaying = false;
  private copy: RecoveryCopy | undefined;
  private identify: (() => Promise<string>) | undefined;
  private readonly listeners = new Set<() => void>();
  private readonly limits: Limits;
  private transactionLimit = journalEntries;
  private byteLimit = journalBytes;

  constructor(
    private connection: Connection<Operation, Limits>,
    private readonly connect: (
      signal?: AbortSignal,
    ) => Promise<Connection<Operation, Limits>>,
    private readonly build: string | undefined,
  ) {
    this.limits = connection.inputLimits();
  }

  inputLimits(): Limits {
    return this.limits;
  }

  get isReplaying(): boolean {
    return this.replaying;
  }

  get recoveryStatus(): RecoveryStatus {
    return {
      unconfirmed: this.journal?.head.pending ?? false,
      savedRevision: this.journal?.head.savedRevision ?? 0,
      savedContentRevision: this.journal?.head.savedContentRevision ?? 0,
      blocked: this.fallback,
      interrupted:
        !this.disposed &&
        !!this.journal &&
        (this.connection.lost || this.unsafe),
      ...(this.replayed ? { replayed: true } : {}),
      ...(this.copy ? { copy: this.copy } : {}),
    };
  }

  subscribeRecovery(listener: () => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  recoveryResourceBytes(): { external: number; embedded: number } {
    let external = 0;
    let embedded = 0;
    for (const entry of this.journal?.entries ?? []) {
      const request = entry.command;
      const command =
        request.operation === "dispatchFrame" && "command" in request
          ? request.command
          : request;
      if (!command || typeof command !== "object" || !("change" in command))
        continue;
      const { change } = command;
      if (!change || typeof change !== "object") continue;
      if ("file" in change && change.file instanceof Blob)
        external += change.file.size;
      if ("bytes" in change && change.bytes instanceof Uint8Array)
        embedded += change.bytes.byteLength;
    }
    return { external, embedded };
  }

  private readonly notify = () => {
    for (const listener of this.listeners) listener();
  };

  get fontPullController() {
    return this.connection.fontPullController;
  }

  async configureFonts(
    options: FontControlOptions,
    signal?: AbortSignal,
  ): Promise<void> {
    await this.connection.configureFonts(options, signal);
    const pull = this.connection.fontPullController;
    if (pull) {
      for (const catalog of pull.catalogs) {
        this.fontState.recordCatalog({
          sourceKey: catalog.sourceKey,
          kind: catalog.kind,
          ...(catalog.trust !== undefined ? { trust: catalog.trust } : {}),
          manifestJson: catalog.manifestJson,
        });
      }
      if (pull.fontPolicy) {
        this.fontState.policy = pull.fontPolicy;
      }
    }
    this.fontState.lastSnapshot = await this.connection
      .getFontSnapshot(signal)
      .catch(() => undefined);
  }

  setFontCatalog(
    control: Omit<SetFontCatalogControl, "operation">,
    signal?: AbortSignal,
  ): Promise<FontCatalogControlResult> {
    this.fontState.recordCatalog(control);
    return this.connection.setFontCatalog(control, signal);
  }

  setFontPolicy(
    control: Omit<SetFontPolicyControl, "operation">,
    signal?: AbortSignal,
  ): Promise<FontSnapshotControlResult> {
    this.fontState.recordPolicy({ operation: "setFontPolicy", ...control });
    return this.connection.setFontPolicy(control, signal).then((snap) => {
      this.fontState.lastSnapshot = snap;
      return snap;
    });
  }

  getFontSnapshot(signal?: AbortSignal): Promise<FontSnapshotControlResult> {
    return this.connection.getFontSnapshot(signal).then((snap) => {
      this.fontState.lastSnapshot = snap;
      return snap;
    });
  }

  supplyFontResource(
    control: Omit<SupplyFontResourceControl, "operation">,
    transfer: Transferable[] = [],
    signal?: AbortSignal,
  ): Promise<SupplyFontResourceControlResult> {
    if (control.status === "supplied") {
      this.fontState.lastSnapshot = undefined;
    }
    return this.connection.supplyFontResource(control, transfer, signal);
  }

  cancelFontOperation(
    operationId: number,
    signal?: AbortSignal,
  ): Promise<CancelFontOperationControlResult> {
    return this.connection.cancelFontOperation(operationId, signal);
  }

  async enableRecovery(options: RecoveryOptions): Promise<RecoveryStatus> {
    if (!this.source || this.journal)
      throw recoveryError("Recovery requires one open source");
    const origin = await this.readPoint(this.connection);
    const { scope, source, format, name, signal } = options;
    const key = typeof scope === "object" ? scope.key : scope;
    if (typeof scope === "object") {
      this.transactionLimit = recoveryLimit(
        scope.maxTransactions,
        journalEntries,
      );
      this.byteLimit = recoveryLimit(scope.maxBytes, journalBytes);
    }
    const fields: Record<string, unknown> = Object.fromEntries(
      Object.entries(this.source),
    );
    const {
      password: _password,
      bytes: _bytes,
      file: _file,
      date: _date,
      dateTime: _dateTime,
      ...setup
    } = fields;
    const original =
      _file instanceof Blob
        ? _file.slice()
        : _bytes instanceof Uint8Array
          ? _bytes
          : source;
    this.identify = async () => {
      const sourceIdentity = (await fingerprint(original, signal)).digest;
      return (
        await fingerprint(
          {
            build: this.build,
            sourceIdentity,
            setup,
            fonts: this.fontState.fonts,
            fontCatalogs: this.fontState.catalogs,
            fontPolicy: this.fontState.policy,
          },
          signal,
        )
      ).digest;
    };
    this.assertActive();
    if (key !== false && this.build && (source || typeof key === "string")) {
      const storageKey = (
        await fingerprint(
          [
            format,
            key ?? [
              name,
              source instanceof Uint8Array
                ? source.byteLength
                : source instanceof Blob
                  ? source.size
                  : source,
            ],
          ],
          signal,
        )
      ).digest;
      try {
        this.storage = await RecoveryStorage.open(storageKey);
        if (this.disposed) this.storage.close();
        this.assertActive();
        const raw = await this.storage.read();
        let stored: Journal | undefined;
        if (raw.head !== undefined || raw.entries.length) {
          const binding = await this.identify();
          this.copy = await readRecoveryCopy(raw.head, raw.copy, binding).catch(
            () => undefined,
          );
          stored = await readJournal(raw, binding);
        }
        signal.throwIfAborted();
        if (stored) {
          if (stored.head.fontSnapshots) {
            this.fontState.snapshots = { ...stored.head.fontSnapshots };
          }
          await this.replace(stored, signal);
          this.stored = stored.head;
          this.journal = stored;
          this.replayed =
            stored.head.tail.revision !== stored.head.origin.revision ||
            stored.head.pending;
          this.identify = undefined;
          return this.recoveryStatus;
        }
      } catch {
        signal.throwIfAborted();
        this.fallback = true;
        return this.recoveryStatus;
      }
    }
    this.point = origin;
    this.connection.watch(this.notify);
    this.journal = {
      head: {
        binding: "",
        origin,
        tail: origin,
        pending: false,
        savedRevision: origin.revision,
        savedContentRevision: origin.revision,
        savedSequence: origin.sequence,
        ...(this.fontState.catalogs.length > 0
          ? { fontCatalogs: [...this.fontState.catalogs] }
          : {}),
        ...(this.fontState.policy !== undefined
          ? { fontPolicy: this.fontState.policy }
          : {}),
        version: 0,
        bytes: 0,
        ...(typeof _date === "string"
          ? { sourceTime: _date }
          : typeof _dateTime === "string"
            ? { sourceTime: _dateTime }
            : {}),
      },
      entries: [],
    };
    return this.recoveryStatus;
  }

  request(
    command: Operation,
    options?: RequestOptions,
    transfer: Transferable[] = [],
  ): Promise<unknown> {
    if (isFontControlBypassOp(command.operation)) {
      if (
        this.fallback &&
        command.operation !== "getFontSnapshot" &&
        command.operation !== "cancelFontOperation"
      ) {
        return Promise.reject(
          recoveryError(
            "Editing is disabled because recovery validation failed",
          ),
        );
      }
      this.fontState.recordCommand(command);
      return this.connection.requestRaw(
        command,
        { ...options, lane: "control" },
        transfer,
      );
    }
    const mode = recoveryMode(command);
    if (this.fallback) {
      if (mode === "edit" || isSource(command))
        return Promise.reject(
          recoveryError(
            "Editing is disabled because recovery validation failed",
          ),
        );
      return this.connection.request(command, options, transfer);
    }
    if (!this.journal) return this.bootstrap(command, options, transfer);
    if (mode === "skip" && options?.lane && options.lane !== "interactive")
      return this.connection.request(command, options, transfer);
    return this.enqueue(async () => {
      this.assertActive();
      if (this.connection.lost || this.unsafe)
        throw recoveryError(
          "Worker stopped. Resume editing to recover confirmed changes.",
        );
      if (isSource(command))
        throw recoveryError("Recovery source is fixed for the open session");
      if (command.operation === "font" || isFontControlOp(command.operation)) {
        this.fontState.recordCommand(command);
        return this.connection.requestRaw(command, options, transfer);
      }
      if (mode === "skip")
        return this.connection.request(command, options, transfer);
      return this.track(command, mode, options, transfer);
    });
  }

  private async bootstrap(
    command: Operation,
    options?: RequestOptions,
    transfer?: Transferable[],
  ) {
    const value = await this.connection.request(command, options, transfer);
    if (isSource(command)) this.source = structuredClone(command);
    this.fontState.recordCommand(command);
    return value;
  }

  private async ensureFontSnapshot(signal?: AbortSignal): Promise<void> {
    if (this.fontState.lastSnapshot !== undefined) return;
    try {
      this.fontState.recordSnapshot(
        await this.connection.getFontSnapshot(signal),
      );
    } catch {
      /* Snapshot capture is best-effort if the session rejects control ops. */
    }
  }

  private async track(
    command: Operation,
    mode: "context" | "edit",
    options: RequestOptions | undefined,
    transfer: Transferable[],
  ): Promise<unknown> {
    const journal = this.journal;
    const before = this.point;
    if (!journal || !before || transfer.length)
      throw recoveryError("The command is unavailable during recovery");
    options?.signal?.throwIfAborted();
    if (mode === "edit") await this.ensureFontSnapshot(options?.signal);
    const clock = new Date().toISOString();
    const owned = stripEphemeralJournalFields(structuredClone(command));
    const size = (await fingerprint(owned, options?.signal)).bytes;
    if (mode === "edit") {
      this.checkJournalBudget(
        journal.head,
        before.sequence + 1,
        this.stagedBytes + size + 256,
      );
    } else if (
      this.staged.length >= journalEntries ||
      this.stagedBytes + size + 256 > journalBytes
    ) {
      throw journalFull();
    }
    const wasPending = journal.head.pending;
    if (mode === "edit" && !wasPending)
      await this.update({ pending: true }, [], undefined, undefined, "relaxed");
    let acknowledgement: Promise<void> | undefined;
    const confirmCb = (after: RecoveryPoint) => {
      acknowledgement = this.confirm(before, after, clock, owned, wasPending);
      return acknowledgement;
    };
    try {
      const initial = await this.connection.requestRaw(
        command,
        { ...options, awaitCancellation: true },
        transfer,
        { before, clock },
        confirmCb,
      );
      if (!isFontPendingResult(initial)) return initial;
      const pull = this.connection.fontPullController;
      if (!pull) {
        await this.connection
          .cancelFontOperation(initial.pending.operationId)
          .catch(() => undefined);
        throw new DocumentError(
          "font",
          "Font resource requested, but no FontPullController is configured",
          "font",
          -1,
          "font",
        );
      }
      if (
        initial.pending.commitPhase === "post-commit-view" &&
        acknowledgement
      ) {
        await acknowledgement;
      }
      return await pull.drivePending(
        initial.pending,
        async (control, ctrlTransfer, ctrlSignal) => {
          const reply = await this.connection.requestRaw(
            control,
            { lane: "control", ...(ctrlSignal ? { signal: ctrlSignal } : {}) },
            ctrlTransfer,
          );
          if (
            control.operation === "supplyFontResource" &&
            control.status === "supplied"
          ) {
            this.fontState.lastSnapshot = undefined;
          }
          return reply;
        },
        async (operationId, phase) => {
          if (phase === "pre-commit" && mode === "edit") {
            await this.ensureFontSnapshot(options?.signal);
          }
          const resumeOpts: RequestOptions = {
            lane: "interactive",
            awaitCancellation: true,
            ...(options?.signal ? { signal: options.signal } : {}),
          };
          return phase === "pre-commit"
            ? this.connection.resumeFontOperation(
                operationId,
                resumeOpts,
                { before, clock },
                confirmCb,
              )
            : this.connection.resumeFontOperation(operationId, resumeOpts);
        },
        options?.signal,
      );
    } catch (error) {
      if (acknowledgement)
        await acknowledgement.catch(() => {
          this.unsafe = true;
        });
      const lost =
        this.connection.lost ||
        this.unsafe ||
        (error instanceof DocumentError && error.code === "worker");
      if (lost) {
        this.unsafe = true;
        this.notify();
        throw recoveryError(
          this.recoveryStatus.unconfirmed
            ? "Worker stopped. The last edit is unconfirmed. Resume editing to check the recovery journal."
            : "Worker stopped. Resume editing to recover confirmed changes.",
        );
      }
      if (!acknowledgement && mode === "edit" && !wasPending)
        await this.update({ pending: false });
      throw error;
    }
  }

  private async confirm(
    before: RecoveryPoint,
    after: RecoveryPoint,
    clock: string,
    command: Operation,
    wasPending: boolean,
  ): Promise<void> {
    const journal = this.journal!;
    if (
      !validPoint(after) ||
      after.sequence !== before.sequence + 1 ||
      after.revision < before.revision
    )
      throw recoveryError("Worker returned an invalid recovery receipt");
    const fontSnapshotId = this.fontState.lastSnapshot?.snapshotId;
    if (this.fontState.lastSnapshot && fontSnapshotId) {
      this.fontState.recordSnapshot(this.fontState.lastSnapshot);
    }
    const data = {
      before,
      after,
      clock,
      command,
      ...(fontSnapshotId !== undefined ? { fontSnapshotId } : {}),
    };
    const identity = await fingerprint(data);
    this.staged.push({ ...data, ...identity });
    this.stagedBytes += identity.bytes;
    if (before.revision !== after.revision) {
      this.checkJournalBudget(journal.head, after.sequence, this.stagedBytes);
      await this.update(
        {
          tail: after,
          pending: false,
          bytes: journal.head.bytes + this.stagedBytes,
          ...(this.fontState.catalogs.length > 0
            ? { fontCatalogs: [...this.fontState.catalogs] }
            : {}),
          ...(this.fontState.policy !== undefined
            ? { fontPolicy: this.fontState.policy }
            : {}),
          ...(Object.keys(this.fontState.snapshots).length > 0
            ? { fontSnapshots: { ...this.fontState.snapshots } }
            : {}),
        },
        this.staged,
      );
      this.staged = [];
      this.stagedBytes = 0;
    } else if (!wasPending && journal.head.pending)
      await this.update({ pending: false });
    this.point = after;
  }

  recoverWorker(): Promise<RecoveryStatus> {
    return this.enqueue(async () => {
      this.assertActive();
      const journal = this.journal;
      if (!journal || (!this.connection.lost && !this.unsafe))
        return this.recoveryStatus;
      if (this.storage) {
        const stored = await readJournal(
          await this.storage.read(),
          journal.head.binding,
        );
        if (
          (this.stored && !stored) ||
          (stored &&
            (stored.head.version !== this.stored?.version ||
              !samePoint(stored.head.tail, journal.head.tail)))
        )
          throw recoveryError(
            "Recovery checkpoint changed; the recovery material was preserved",
          );
        if (stored) this.journal = stored;
      }
      try {
        await this.replace(this.journal ?? journal);
      } catch (error) {
        if (
          error instanceof DocumentError &&
          error.message.includes("font snapshot")
        ) {
          this.fallback = true;
          this.notify();
        }
        throw error;
      }
      return this.recoveryStatus;
    });
  }

  confirmSave(
    revision: number,
    contentRevision: number,
    copy?: Pick<RecoveryCopy, "source" | "name">,
  ): Promise<void> {
    return this.enqueue(async () => {
      const journal = this.journal;
      if (
        !journal ||
        revision < journal.head.savedRevision ||
        (revision === journal.head.savedRevision &&
          (!copy || this.copy?.revision === revision))
      )
        return;
      const checkpoint = journal.entries.find(
        (entry) =>
          entry.after.revision === revision && entry.before.revision < revision,
      );
      if (!checkpoint && revision !== journal.head.origin.revision)
        throw recoveryError("Saved revision exceeds the recovery checkpoint");
      const savedCopy = copy
        ? { digest: (await fingerprint(copy)).digest, revision }
        : undefined;
      const saved = {
        savedRevision: revision,
        savedContentRevision: contentRevision,
        savedSequence:
          checkpoint?.after.sequence ?? journal.head.origin.sequence,
      };
      const { savedSequence } = saved;
      let packed: RecoveryCheckpoint | undefined;
      let packedHead: JournalHead["checkpoint"];
      let retained: JournalEntry[] | undefined;
      const prefix =
        this.storage &&
        checkpoint &&
        savedSequence - (journal.head.checkpoint?.sequence ?? 0) >=
          checkpointInterval
          ? journal.entries.slice(0, savedSequence)
          : undefined;
      const result = prefix ? await packCheckpoint(prefix) : undefined;
      const commandBytes =
        prefix?.reduce((total, entry) => total + entry.bytes, 0) ?? 0;
      if (
        result &&
        checkpoint &&
        result.bytes + journal.head.bytes - commandBytes <= this.byteLimit
      ) {
        packed = result.checkpoint;
        packedHead = {
          sequence: savedSequence,
          digest: result.digest,
          encodedBytes: result.bytes,
          commandBytes,
        };
        const validated = await readJournal(
          {
            head: {
              ...journal.head,
              ...saved,
              checkpoint: packedHead,
              tail: checkpoint.after,
              bytes: packedHead.commandBytes,
            },
            entries: [],
            checkpoint: packed,
          },
          journal.head.binding,
        );
        if (!validated)
          throw recoveryError("Recovery checkpoint could not be verified");
        const candidate = await this.replayCandidate(validated);
        candidate.dispose(false);
        retained = validated.entries;
      }
      await this.update(
        {
          ...saved,
          ...(savedCopy ? { savedCopy } : {}),
          ...(packedHead ? { checkpoint: packedHead } : {}),
        },
        [],
        copy,
        packed,
      );
      if (retained)
        journal.entries = [
          ...retained,
          ...journal.entries.slice(savedSequence),
        ];
      if (copy) this.copy = { ...copy, revision };
    });
  }

  private async update(
    changes: Partial<JournalHead>,
    entries: readonly JournalEntry[] = [],
    copy?: Pick<RecoveryCopy, "source" | "name">,
    checkpoint?: RecoveryCheckpoint,
    durability: IDBTransactionDurability = "strict",
  ): Promise<void> {
    const journal = this.journal!;
    const binding =
      this.storage && this.identify
        ? await this.identify()
        : journal.head.binding;
    const next = {
      ...journal.head,
      ...changes,
      binding,
      version: journal.head.version + 1,
    };
    if (this.storage) {
      await this.storage.update(
        this.stored,
        next,
        entries,
        copy,
        checkpoint,
        durability,
      );
      this.stored = next;
      this.identify = undefined;
    }
    journal.head = next;
    journal.entries.push(...entries);
  }

  private async replace(journal: Journal, signal?: AbortSignal): Promise<void> {
    const candidate = await this.replayCandidate(journal, signal);
    this.connection.dispose(false);
    this.connection = candidate;
    candidate.watch(this.notify);
    this.point = journal.head.tail;
    this.staged = [];
    this.stagedBytes = 0;
    this.unsafe = false;
  }

  private async replayCandidate(
    journal: Journal,
    signal?: AbortSignal,
  ): Promise<Connection<Operation, Limits>> {
    this.replaying = true;
    try {
      const candidate = await this.connect(signal);
      let blockedByFonts = false;
      try {
        this.assertActive();
        if (!this.source) throw recoveryError("Recovery source is unavailable");
        const options = signal ? { signal } : undefined;
        const pullController = this.connection.fontPullController;
        if (pullController) candidate.attachFontPull(pullController);
        await candidate.requestRaw(
          sourceAtClock(this.source, journal.head.sourceTime),
          options,
        );
        for (const catalog of journal.head.fontCatalogs ??
          this.fontState.catalogs) {
          await candidate.setFontCatalog(
            {
              sourceKey: catalog.sourceKey,
              kind: catalog.kind,
              manifestJson: catalog.manifestJson,
              ...(catalog.trust !== undefined ? { trust: catalog.trust } : {}),
            },
            signal,
          );
        }
        const policy = journal.head.fontPolicy ?? this.fontState.policy;
        if (policy) await candidate.setFontPolicy(policy, signal);
        for (const font of this.fontState.fonts) {
          await candidate.requestRaw(font, options);
        }
        const origin = await this.readPoint(candidate);
        if (!samePoint(origin, journal.head.origin))
          throw recoveryError(
            "Original document revision does not match the recovery checkpoint",
          );
        const snapshotMap =
          journal.head.fontSnapshots ?? this.fontState.snapshots;
        for (const entry of journal.entries) {
          signal?.throwIfAborted();
          const { before, after, clock, command: edit, fontSnapshotId } = entry;
          const point = await candidate.request(
            edit as Operation,
            options,
            [],
            {
              before,
              expected: after,
              clock,
            },
          );
          if (!validPoint(point) || !samePoint(point, after))
            throw recoveryError(
              "Replayed command did not match its recovery receipt",
            );
          if (fontSnapshotId !== undefined) {
            const expectedFaces = snapshotMap[fontSnapshotId];
            if (expectedFaces && expectedFaces.length > 0) {
              const actualSnap = await candidate.getFontSnapshot(signal);
              if (!sameFaceSet(expectedFaces, actualSnap.loadedFaces)) {
                blockedByFonts = true;
                throw recoveryError(
                  `Required font snapshot "${fontSnapshotId}" is missing or digest drifted during recovery`,
                );
              }
            }
          }
        }
        if (!samePoint(await this.readPoint(candidate), journal.head.tail))
          throw recoveryError(
            "Candidate did not reach the confirmed recovery checkpoint",
          );
        this.assertActive();
        return candidate;
      } catch (error) {
        candidate.dispose(false);
        signal?.throwIfAborted();
        if (blockedByFonts) {
          this.fallback = true;
          throw error;
        }
        throw recoveryError(
          "Recovery validation failed. The original and recovery material were preserved.",
        );
      }
    } finally {
      this.replaying = false;
    }
  }

  createSceneRaster(): SceneRasterClient {
    let owner = this.connection;
    let raster = owner.createSceneRaster();
    return {
      paint: (frame) => {
        if (owner !== this.connection) {
          raster.dispose();
          owner = this.connection;
          raster = owner.createSceneRaster();
        }
        return raster.paint(frame);
      },
      dispose: () => raster.dispose(),
    };
  }

  dispose(): void {
    this.disposed = true;
    this.source = undefined;
    this.fontState.clear();
    this.identify = undefined;
    this.copy = undefined;
    this.connection.dispose();
    this.listeners.clear();
    void this.pending.finally(() => this.storage?.close());
  }

  private enqueue<T>(work: () => Promise<T>): Promise<T> {
    const task = this.pending.then(work);
    this.pending = task.catch(() => {});
    return task;
  }

  private async readPoint(
    connection: Connection<Operation, Limits>,
  ): Promise<RecoveryPoint> {
    const value = await connection.requestRaw({ operation: "recoveryPoint" });
    if (!validPoint(value))
      throw recoveryError("Worker returned an invalid recovery checkpoint");
    return value;
  }

  private assertActive(): void {
    if (this.disposed) throw recoveryError("Editor is closed");
  }

  private checkJournalBudget(
    head: JournalHead,
    sequence: number,
    bytes: number,
  ): void {
    if (
      sequence > this.transactionLimit ||
      retainedJournalBytes(head) + bytes > this.byteLimit
    )
      throw journalFull();
  }
}

function journalFull(): DocumentError {
  return new DocumentError(
    "limit-exceeded",
    "Recovery journal is full. Save a copy and reopen it to continue.",
    "",
    -1,
  );
}

function recoveryLimit(value: number | undefined, maximum: number): number {
  if (value === undefined) return maximum;
  if (!Number.isSafeInteger(value) || value < 1 || value > maximum)
    throw new DocumentError(
      "invalid-operation",
      "Invalid recovery journal budget",
      "",
      -1,
    );
  return value;
}

function sourceAtClock<T extends RecoveryOperation>(
  source: T,
  clock: string | undefined,
): T {
  if (clock === undefined) return source;
  if ("date" in source && typeof source.date === "string")
    return { ...source, date: clock };
  if ("dateTime" in source && typeof source.dateTime === "string")
    return { ...source, dateTime: clock };
  return source;
}
