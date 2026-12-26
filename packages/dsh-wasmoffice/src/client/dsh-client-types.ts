import { WASMOFFICE_API_PREFIX } from "../live-protocol.js";

/** Parsed DSH `dsh-resource://file/...` address. */
export type FileAddress =
  | {
      readonly scope: "session";
      readonly sessionId: string;
      readonly path: string;
    }
  | {
      readonly scope: "absolute";
      readonly path: string;
    };

export const FILE_ADDRESS_PREFIX = "dsh-resource://file/";

function isDriveSegment(segment: string | undefined): boolean {
  return segment !== undefined && /^[A-Za-z]:$/.test(segment);
}

/** Parse a DSH file resource address without resolving `.` or `..`. */
export function parseFileAddress(address: string): FileAddress | undefined {
  try {
    if (!address.startsWith(FILE_ADDRESS_PREFIX)) return undefined;
    const end = address.search(/[?#]/);
    const [scope, ...rest] = address
      .slice(FILE_ADDRESS_PREFIX.length, end === -1 ? undefined : end)
      .split("/");
    if (scope === "session") {
      const [id, ...segments] = rest;
      if (id === undefined || id === "" || segments.length === 0) {
        return undefined;
      }
      return {
        scope,
        sessionId: decodeURIComponent(id),
        path: segments.map(decodeURIComponent).join("/"),
      };
    }
    if (scope === "absolute") {
      const unc = rest[0] === "" && rest.length > 1;
      const segments = (unc ? rest.slice(1) : rest).map(decodeURIComponent);
      if (segments.length === 0 || segments[0] === "") return undefined;
      if (unc) return { scope, path: `//${segments.join("/")}` };
      return {
        scope,
        path: isDriveSegment(segments[0])
          ? segments.join("/")
          : `/${segments.join("/")}`,
      };
    }
    return undefined;
  } catch {
    return undefined;
  }
}

/** Return the decoded basename of a DSH file address for display in tab chips. */
export function fileAddressBasename(address: string): string {
  const parsed = parseFileAddress(address);
  const segments = (parsed?.path ?? address)
    .split("/")
    .filter((segment) => segment.length > 0);
  return segments[segments.length - 1] ?? address;
}

/** Build a session-scoped DSH file resource address for a workspace-relative path. */
export function buildSessionFileAddress(
  sessionId: string,
  relativePath: string,
): string {
  const encodedId = encodeURIComponent(sessionId);
  const segments = relativePath
    .split("/")
    .filter((seg) => seg.length > 0)
    .map((seg) => encodeURIComponent(seg));
  return `${FILE_ADDRESS_PREFIX}session/${encodedId}/${segments.join("/")}`;
}

/** Resolve the `/wasmoffice-api` base URL respecting subpaths/reverse proxies. */
export function resolveApiBase(): string {
  const basePath =
    typeof document !== "undefined" && document.baseURI
      ? new URL(".", document.baseURI).pathname.replace(/\/$/, "")
      : "";
  return `${basePath}${WASMOFFICE_API_PREFIX}`;
}

export type SidebarTabPriority = "extension" | "builtin" | "fallback";

export interface SidebarRightTabDefinition {
  readonly id: string;
  readonly kind: string;
  readonly patterns?: readonly string[];
  readonly priority?: SidebarTabPriority;
  readonly keepMounted?: boolean;
  readonly canOpen?: (address: string) => boolean;
  readonly title: (address: string) => string;
}

export interface SidebarRightTabsService {
  register(definition: SidebarRightTabDefinition): () => void;
}

export interface SidebarRightService {
  readonly mounted?: {
    getSnapshot?(): string | undefined;
  };
  openResource?(
    address: string,
    options?: {
      readonly kind?: string;
      readonly paneId?: string;
      readonly replaceTab?: boolean;
      readonly revealIfOpened?: boolean;
      readonly params?: Readonly<Record<string, unknown>>;
    },
  ): void;
  openTab?(
    kind: string,
    options?: {
      readonly paneId?: string;
      readonly replaceTab?: boolean;
      readonly params?: Readonly<Record<string, unknown>>;
    },
  ): void;
  focus?(tabId: string): void;
  close?(tabId: string): void;
}

export interface TabInfoSnapshot {
  readonly sidebar?: {
    readonly expanded?: boolean;
    readonly fullscreen?: boolean;
  };
  readonly tab: {
    readonly id?: string;
    readonly contentId: string;
    readonly visible?: boolean;
    readonly navigation?: {
      readonly address?: string;
      readonly params?: Readonly<Record<string, unknown>>;
    };
    readonly actions?: {
      readonly close?: () => void;
    };
  };
}

export interface DshLocaleService {
  register(
    namespace: string,
    dictionaries: Readonly<Record<string, Readonly<Record<string, string>>>>,
  ): () => void;
  getSnapshot?(): { readonly active?: string };
}

export interface DshSlotsService {
  inject(key: string, callback: () => (() => void) | void): () => void;
  register(
    options: { readonly name: string } & Readonly<Record<string, unknown>>,
    component: unknown,
  ): () => void;
}

export interface DshClientContext {
  readonly slots: DshSlotsService;
  readonly locale?: DshLocaleService;
  get?(name: string): unknown;
  effect?(
    callback: () => (() => void) | void,
    label?: string,
  ): (() => void) | void;
  inject?(
    services: readonly string[],
    callback: (scope: DshClientContext) => void,
  ): (() => void) | void;
}
