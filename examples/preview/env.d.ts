interface ImportMeta {
  readonly dir: string;
}

interface BunFileLike extends Blob {
  readonly size: number;
}

interface BunBuildLog {
  readonly level: string;
  readonly message: string;
}

interface BunBuildOutput {
  readonly success: boolean;
  readonly logs: readonly BunBuildLog[];
}

interface BunSpawnSyncResult {
  readonly exitCode: number;
}

interface BunServer {
  readonly port: number;
  readonly hostname: string;
  stop(closeActiveConnections?: boolean): void;
}

declare const Bun: {
  serve(options: {
    readonly hostname: string;
    readonly port: number;
    readonly fetch: (request: Request) => Response | Promise<Response>;
  }): BunServer;
  build(options: {
    readonly entrypoints: readonly string[];
    readonly outdir: string;
    readonly target: "browser" | "bun" | "node";
    readonly format?: "esm" | "cjs" | "iife";
    readonly naming?: string;
    readonly external?: readonly string[];
  }): Promise<BunBuildOutput>;
  file(filePath: string): BunFileLike;
  spawnSync(
    cmd: readonly string[],
    options?: {
      readonly cwd?: string;
      readonly stdout?: "pipe" | "inherit";
      readonly stderr?: "pipe" | "inherit";
    },
  ): BunSpawnSyncResult;
};

declare const process: {
  readonly argv: readonly string[];
  readonly env: Readonly<Record<string, string | undefined>>;
  exit(code?: number): never;
  on(event: "SIGINT" | "SIGTERM", listener: () => void): void;
};

declare module "node:crypto" {
  export interface Hash {
    update(data: string | Uint8Array): this;
    digest(encoding: "hex"): string;
  }
  export function createHash(algorithm: "sha256"): Hash;
}

declare module "node:fs" {
  export interface Dirent {
    readonly name: string;
    isDirectory(): boolean;
    isFile(): boolean;
  }
  export interface Stats {
    isFile(): boolean;
  }
  export function existsSync(filePath: string): boolean;
  export function mkdirSync(
    dirPath: string,
    options?: { readonly recursive?: boolean },
  ): void;
  export function readdirSync(
    dirPath: string,
    options: { readonly withFileTypes: true },
  ): Dirent[];
  export function readFileSync(filePath: string): Uint8Array;
  export function readFileSync(filePath: string, encoding: "utf8"): string;
  export function realpathSync(filePath: string): string;
  export function statSync(filePath: string): Stats;
  export function writeFileSync(
    filePath: string,
    data: string | Uint8Array,
    encoding?: "utf8",
  ): void;
  const fsDefault: {
    existsSync: typeof existsSync;
    mkdirSync: typeof mkdirSync;
    readdirSync: typeof readdirSync;
    readFileSync: typeof readFileSync;
    realpathSync: typeof realpathSync;
    statSync: typeof statSync;
    writeFileSync: typeof writeFileSync;
  };
  export default fsDefault;
}

declare module "node:path" {
  export const sep: string;
  export function basename(filePath: string, suffix?: string): string;
  export function join(...segments: readonly string[]): string;
  export function relative(from: string, to: string): string;
  export function resolve(...segments: readonly string[]): string;
  const pathDefault: {
    readonly sep: typeof sep;
    basename: typeof basename;
    join: typeof join;
    relative: typeof relative;
    resolve: typeof resolve;
  };
  export default pathDefault;
}
