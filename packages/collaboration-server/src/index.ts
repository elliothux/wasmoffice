export {
  WOCB_MAGIC_0,
  WOCB_MAGIC_1,
  WOCB_MAGIC_2,
  WOCB_MAGIC_3,
  WOCB_MAJOR_VERSION,
  WOCB_HEADER_SIZE,
  REQUIRED_FLAG_MASK,
  OPTIONAL_FLAG_MASK,
  FLAG_HAS_EXTENSIONS,
  DEFAULT_MAX_FRAME_BYTES,
  MAX_PRESENCE_FRAME_BYTES,
  DEFAULT_MAX_BATCH_STEPS,
  DEFAULT_MAX_PENDING_BATCHES,
  DEFAULT_MAX_PENDING_BYTES,
  DEFAULT_GAP_WAIT_MS,
  MessageType,
  CollaborationError,
  isCollaborationError,
  isMessageType,
  formatBigIntDecimal,
  parseBigIntDecimal,
  computeSha256Hex,
  canonicalizeJsonString,
  encodeFrame,
  decodeFrame,
} from "./protocol.js";
export type {
  MessageTypeValue,
  CollaborationErrorCode,
  CollaborationErrorOptions,
  JsonPrimitive,
  JsonValue,
  JsonObject,
  JsonArray,
  FrameExtension,
  EncodeFrameInput,
  DecodedFrame,
  DecodeFrameOptions,
} from "./protocol.js";

export { createWebSocketServer } from "./ws-server.js";
export type {
  WebSocketConnection,
  WebSocketServerOptions,
  AttachOptions,
  ListenResult,
  CloseOptions,
  WebSocketServer,
} from "./ws-server.js";

export {
  createMemorySource,
  readAllSource,
  verifySourceDigest,
  throwIfAborted,
  roomKey,
  genKey,
  assertValidDigest,
} from "./storage-types.js";
export type {
  ImmutableSource,
  StorageScope,
  LoadDocumentInput,
  DocumentRecord,
  SaveDocumentInput,
  SavedDocumentResult,
  SnapshotRecord,
  SaveSnapshotInput,
  SavedSnapshotResult,
  UpdateTransactionInput,
  AppendUpdatesInput,
  UpdateReceipt,
  LoadUpdatesInput,
  StoredUpdateEntry,
  LoadUpdatesResult,
  PutAssetInput,
  AssetResult,
  LoadAssetInput,
  LookupReceiptInput,
  AcquireLeaseInput,
  RenewLeaseInput,
  ReleaseLeaseInput,
  LeaseRecord,
  VersionRecord,
  ListVersionsInput,
  ListVersionsResult,
  RecordVersionInput,
  RoomMetaRecord,
  GetRoomMetaInput,
  SetGenerationInput,
  SetGenerationResult,
  BackupManifestEntry,
  BackupManifest,
  StorageAdapter,
  FaultHookPoint,
  FaultHookContext,
  FaultHook,
  FaultHookMap,
} from "./storage-types.js";

export { createMemoryStorage } from "./storage-memory.js";
export type {
  MemoryStorageOptions,
  MemoryRoomState,
  MemoryStorageAdapter,
} from "./storage-memory.js";

export { createSqliteStorage } from "./storage-sqlite.js";
export type {
  SqliteSynchronousMode,
  SqliteStorageOptions,
  SqliteStorageAdapter,
} from "./storage-sqlite.js";

export {
  createPostgresS3Storage,
  POSTGRES_SCHEMA_SQL,
} from "./storage-postgres-s3.js";
export type {
  PgQueryResult,
  PgClient,
  PgPool,
  S3PutIfAbsentInput,
  S3PutIfAbsentResult,
  S3ObjectStore,
  PubSubClient,
  HighWatermarkHint,
  PostgresS3StorageOptions,
  PostgresS3StorageAdapter,
} from "./storage-postgres-s3.js";

export {
  DEFAULT_COMPACTION_TAIL_BATCHES,
  DEFAULT_COMPACTION_TAIL_BYTES,
  DEFAULT_OFFLINE_DAYS,
  resolveCompactionThresholds,
  shouldCompact,
  evaluateTombstoneGc,
  compactRoom,
} from "./compaction.js";
export type {
  CompactionThresholds,
  TombstoneGcProof,
  TombstoneGcDecision,
  CompactRoomInput,
  CompactionResult,
} from "./compaction.js";

export {
  createJsonLogger,
  formatMetricsPrometheus,
  createHttpEndpointHandler,
  RestoreManager,
} from "./management.js";
export type {
  SanitizedLogEvent,
  SanitizedLogger,
  ServerMetricsSnapshot,
  ListVersionsRequest,
  PreviewRestoreRequest,
  RestorePlan,
  RestoreVersionRequest,
  RestoreVersionResult,
  CheckpointRequest,
  HttpEndpointsOptions,
  RestoreManagerOptions,
} from "./management.js";

export { RoomManager } from "./room-manager.js";
export type {
  AuthorizeAction,
  AuthPrincipal,
  AuthenticateInput,
  AuthorizeInput,
  AuthorizeDecision,
  SeedCandidateInput,
  ValidateUpdateInput,
  ValidateUpdateResult,
  ExportSaveInput,
  BuildSnapshotInput,
  SaveRoomResult,
  IncompleteSaveReport,
  RoomPeer,
  RoomManagerOptions,
} from "./room-manager.js";

export { createCollaborationServer } from "./server.js";
export type {
  CollaborationServerOptions,
  ServerCloseResult,
  CollaborationServer,
} from "./server.js";

export {
  validateConfig,
  checkConfigPermissions,
  loadConfigFile,
} from "./config.js";
export type {
  AuthConfig,
  StorageConfig,
  LimitsConfig,
  ServerConfig,
} from "./config.js";

export { runCli } from "./cli.js";
