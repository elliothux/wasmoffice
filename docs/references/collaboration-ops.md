# Collaboration Server Operations and Recovery Runbook

This runbook covers deployment, health monitoring, backup, restore, and incident recovery for `@wasmoffice/collaboration-server`. See [P47](../implemented/p47-collaboration-sdk.md) and [P52](../implemented/p52-collaboration-service.md) for architecture and contract details.

## Verification Status

| Component | Status |
| --- | --- |
| WOCB v1 frame codec & RFC 6455 WebSocket server | Verified by local unit tests (`bun test packages/collaboration-server/tests/*.test.ts`) |
| Memory storage adapter & 8 fault hooks | Verified by local unit tests |
| SQLite WAL adapter (`node:sqlite` `DatabaseSync`) + atomic object files | Verified by local unit tests including restart & corruption checks |
| PostgreSQL + S3 + Redis Pub/Sub adapter | Verified against live local containers (`postgres:17-alpine`, `rustfs/rustfs` v1.1.0 S3 `If-None-Match: *`, `redis:7-alpine`) via `docker/collab-services.compose.yml` and CI `collab-services-test` job (`tests/integration/p52-postgres-s3-redis.test.ts`), plus strict typed in-memory mocks |
| Multi-stage Node 26 Dockerfile & TLS reverse proxy | Defined; **unverified** in container/production environments |
| Power-loss durability testing | **Unverified** on physical storage hardware |

## Configuration and Startup

1. Create `office.json` with strict keys (unknown keys are rejected):

   ```json
   {
     "listen": "0.0.0.0:8080",
     "mode": "authoritative",
     "wsPath": "/collaboration",
     "allowedOrigins": ["https://app.example.com"],
     "auth": {
       "endpoint": "https://host.example.com/office/grants",
       "timeoutMs": 5000
     },
     "storage": {
       "kind": "sqlite",
       "path": "/data/rooms.db",
       "objects": "/data/objects",
       "synchronous": "FULL"
     },
     "limits": {
       "maxFrameBytes": 1048576,
       "maxPeers": 100,
       "offlineDays": 30,
       "maxSendQueueBytes": 8388608,
       "compactionTailBatches": 1000,
       "compactionTailBytes": 16777216
     },
     "managementTokenEnv": "COLLAB_MGMT_TOKEN"
   }
   ```

2. Validate configuration and directory permissions:

   ```sh
   wasmoffice-collaboration check --config ./office.json
   ```

3. Start the server:

   ```sh
   wasmoffice-collaboration serve --config ./office.json
   ```

4. For multi-node deployments (`storage.kind = "postgres-s3"`), embed `createCollaborationServer` with `createPostgresS3Storage({ sql, objects, pubsub })` and apply `POSTGRES_SCHEMA_SQL` before starting traffic.

## Security Boundaries

- Terminate TLS at a trusted reverse proxy in front of the server.
- Configure `allowedOrigins` to reject unexpected browser origins during WebSocket upgrade.
- Use `https://` for `auth.endpoint`. Plain `http://` is rejected for non-localhost hosts unless `allowInsecureHttp: true` is explicitly set.
- Auth endpoint outages fail closed (`forbidden`).
- Protect `/drain` and `/metrics` with `managementTokenEnv` (Bearer token) or network isolation.
- Logs and metrics omit tokens, document bodies, raw WebSocket frames, and file paths.

## Health, Drain, and Graceful Shutdown

| Endpoint | Method | Purpose |
| --- | --- | --- |
| `/healthz` | `GET` | Liveness probe (`200 {"status":"ok"}`). |
| `/readyz` | `GET` | Readiness probe (`200` when accepting and storage is healthy; `503` when draining or unhealthy). |
| `/drain` | `POST` | Enters drain mode; `/readyz` returns `503`. |
| `/metrics` | `GET` | Sanitized JSON metrics, or Prometheus text format with `?format=prometheus` or `Accept: text/plain`. |

On `SIGINT`/`SIGTERM`, the server enters drain mode, stops accepting new connections, waits for in-flight saves (reporting any incomplete saves in shutdown logs), releases room write leases, and closes storage.

## Backup and Restore (SQLite)

1. Never share a SQLite WAL database file across multiple nodes on a network filesystem.
2. Call `sqliteStorage.exportBackupManifest()` to capture the referenced immutable object keys, digests, and sizes alongside the database file.
3. Back up `rooms.db` (plus `-wal` and `-shm` if live, or via SQLite backup API) together with all object files listed in the manifest.
4. After restoring to a clean host, call `sqliteStorage.verifyIntegrity()` before opening traffic. Missing or corrupted objects fail explicitly with `storage-unavailable`.

## Version Restore Procedure

1. Call `server.listVersions({ tenantId, documentId })` to locate the target version ID.
2. Call `server.previewRestore({ tenantId, documentId, versionId })` to obtain `{ id, head, diffSummary }`.
3. Call `server.restoreVersion({ planId: plan.id, expectedHead: plan.head, requestId })` with a unique `requestId`. Retrying with the same `requestId` is idempotent.
4. The restore records a backup marker of the previous head, increments the room `generation`, and disconnects old-generation peers with `wrong-generation`. Clients must reconnect and re-authorize on the new generation.

## Compaction and Tombstone GC

- Compaction triggers by default at `1,000` tail batches or `16 MiB` of tail payload bytes.
- Compaction verifies the new snapshot before switching the room pointer and retains the previous valid snapshot plus its tail.
- Log trimming is separate from CRDT tombstone GC. `evaluateTombstoneGc` refuses GC unless the caller proves no reconnectable peer, active undo stack, pending causal dependency, or live anchor needs legacy identities.

## Failure Modes

- **Sequence gap or object corruption**: `loadUpdates` and `verifyIntegrity` return `storage-unavailable` instead of skipping entries. Stop writes and recover from the previous valid snapshot and backup manifest.
- **Expired lease or stale fence**: Writes fail with `conflict`. The server must re-acquire a lease (incrementing `fence`) before retrying.
- **Slow consumer**: Connections whose queued outbound frames exceed `maxSendQueueBytes` (default `8 MiB`) are disconnected cleanly with close code `1008` and recover via reconnect and `SYNC`.
- **External document replacement**: `saveDocument` fails with `conflict` when `expectedVersion` does not match the current stored version.
