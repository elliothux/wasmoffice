import {
  CustomObjectHost,
  type CustomObjectCommandQueue,
  type CustomObjectDeleteResult,
  type CustomObjectDoubleClickOutcome,
  type CustomObjectInfo,
  type CustomObjectMutationResult,
  type CustomObjectPlugin,
  type CustomObjectSessionAdapter,
  type UpsertCustomObjectWireRequest,
} from "@wasmoffice/web-core/custom-objects";
import type {
  ProtocolCustomObjectDeleteResult,
  ProtocolCustomObjectListResult,
  ProtocolCustomObjectMutationResult,
  ProtocolDeleteCustomObjectRequest,
  ProtocolDuplicateCustomObjectRequest,
  ProtocolListCustomObjectsRequest,
  ProtocolUpsertCustomObjectRequest,
} from "@wasmoffice/wasm/protocol-manifest";

export type PptxCustomObjectWireCommand =
  | ({
      readonly operation: "listPptxCustomObjects";
    } & ProtocolListCustomObjectsRequest)
  | ({
      readonly operation: "upsertPptxCustomObject";
    } & ProtocolUpsertCustomObjectRequest)
  | ({
      readonly operation: "deletePptxCustomObject";
    } & ProtocolDeleteCustomObjectRequest)
  | ({
      readonly operation: "duplicatePptxCustomObject";
    } & ProtocolDuplicateCustomObjectRequest);

export interface PptxCustomObjectClient {
  getRevision(): number;
  executeRaw(command: PptxCustomObjectWireCommand): Promise<unknown>;
  onRevision?(revision: number): void;
}

export interface PptxCustomObjectHostOptions {
  readonly client: PptxCustomObjectClient;
  readonly queue: CustomObjectCommandQueue;
  readonly host?: CustomObjectHost | undefined;
}

export interface PptxCustomObjectHostHandle {
  readonly host: CustomObjectHost;
  readonly adapter: CustomObjectSessionAdapter;
  registerPlugin(plugin: CustomObjectPlugin): () => void;
  listObjects(namespace?: string): Promise<readonly CustomObjectInfo[]>;
  upsertObject(
    input: Omit<UpsertCustomObjectWireRequest, "revision">,
  ): Promise<CustomObjectMutationResult>;
  deleteObject(
    namespace: string,
    objectId: string,
  ): Promise<CustomObjectDeleteResult>;
  duplicateObject(
    namespace: string,
    objectId: string,
    options?: {
      readonly newObjectId?: string | undefined;
      readonly offsetX?: number | undefined;
      readonly offsetY?: number | undefined;
    },
  ): Promise<CustomObjectMutationResult>;
  handleDoubleClick(
    object: CustomObjectInfo,
    context?: { readonly signal?: AbortSignal | undefined },
  ): Promise<CustomObjectDoubleClickOutcome>;
}

/** Adapts a PPTX raw command client to the shared `CustomObjectSessionAdapter` contract. */
export function createPptxCustomObjectAdapter(
  client: PptxCustomObjectClient,
): CustomObjectSessionAdapter {
  return {
    format: "pptx",
    getRevision() {
      return client.getRevision();
    },
    async listCustomObjects(namespace) {
      const res = (await client.executeRaw({
        operation: "listPptxCustomObjects",
        revision: client.getRevision(),
        ...(namespace !== undefined ? { namespace } : {}),
      })) as ProtocolCustomObjectListResult;
      client.onRevision?.(res.revision);
      return res.objects;
    },
    async upsertCustomObject(input) {
      const res = (await client.executeRaw({
        operation: "upsertPptxCustomObject",
        revision: input.revision,
        pluginId: input.pluginId,
        namespace: input.namespace,
        objectId: input.objectId,
        version: input.version,
        payloadJson: input.payloadJson,
        geometry: input.geometry,
        ...(input.vectorScene !== undefined
          ? { vectorScene: input.vectorScene }
          : {}),
        bytes: input.bytes,
      })) as ProtocolCustomObjectMutationResult;
      client.onRevision?.(res.revision);
      return res;
    },
    async deleteCustomObject(input) {
      const res = (await client.executeRaw({
        operation: "deletePptxCustomObject",
        revision: input.revision,
        namespace: input.namespace,
        objectId: input.objectId,
      })) as ProtocolCustomObjectDeleteResult;
      client.onRevision?.(res.revision);
      return res;
    },
    async duplicateCustomObject(input) {
      const res = (await client.executeRaw({
        operation: "duplicatePptxCustomObject",
        revision: input.revision,
        namespace: input.namespace,
        objectId: input.objectId,
        ...(input.newObjectId !== undefined
          ? { newObjectId: input.newObjectId }
          : {}),
        ...(input.offsetX !== undefined ? { offsetX: input.offsetX } : {}),
        ...(input.offsetY !== undefined ? { offsetY: input.offsetY } : {}),
      })) as ProtocolCustomObjectMutationResult;
      client.onRevision?.(res.revision);
      return res;
    },
  };
}

/** Coordinates PPTX custom object plugins, double-click editing, and atomic queued mutations. */
export function createPptxCustomObjectHost(
  options: PptxCustomObjectHostOptions,
): PptxCustomObjectHostHandle {
  const host = options.host ?? new CustomObjectHost();
  const adapter = createPptxCustomObjectAdapter(options.client);
  return {
    host,
    adapter,
    registerPlugin(plugin) {
      return host.register(plugin);
    },
    listObjects(namespace) {
      return adapter.listCustomObjects(namespace);
    },
    upsertObject(input) {
      return host.upsertObject(adapter, options.queue, input);
    },
    deleteObject(namespace, objectId) {
      return options.queue.enqueue(() =>
        adapter.deleteCustomObject({
          revision: adapter.getRevision(),
          namespace,
          objectId,
        }),
      );
    },
    duplicateObject(namespace, objectId, extra) {
      return options.queue.enqueue(() =>
        adapter.duplicateCustomObject({
          revision: adapter.getRevision(),
          namespace,
          objectId,
          ...(extra?.newObjectId !== undefined
            ? { newObjectId: extra.newObjectId }
            : {}),
          ...(extra?.offsetX !== undefined ? { offsetX: extra.offsetX } : {}),
          ...(extra?.offsetY !== undefined ? { offsetY: extra.offsetY } : {}),
        }),
      );
    },
    handleDoubleClick(object, context) {
      return host.handleDoubleClick(object, adapter, options.queue, context);
    },
  };
}
