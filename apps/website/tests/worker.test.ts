import { describe, expect, test } from "bun:test";
import { sdkVersion } from "@wasmoffice/wasm/engine-source";
import worker from "../src/worker";

function createStubEnv() {
  const seenUrls: string[] = [];
  const env = {
    ASSETS: {
      fetch(input: RequestInfo | URL): Promise<Response> {
        const url =
          input instanceof Request
            ? input.url
            : input instanceof URL
              ? input.toString()
              : input;
        seenUrls.push(url);
        return Promise.resolve(new Response("asset-ok", { status: 200 }));
      },
    } as Fetcher,
  };
  return { env, seenUrls };
}

describe("website worker Swift and Go routes", () => {
  test("redirects SwiftPM GET info/refs with query string via 307", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request(
        "https://wasmoffice.dev/wasmoffice.git/info/refs?service=git-upload-pack",
      ),
      env,
    );
    expect(res.status).toBe(307);
    expect(res.headers.get("location")).toBe(
      "https://github.com/elliothux/wasmoffice-swift.git/info/refs?service=git-upload-pack",
    );
    expect(res.headers.get("cache-control")).toBe("no-store");
  });

  test("redirects SwiftPM POST git-upload-pack via 307", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/wasmoffice.git/git-upload-pack", {
        method: "POST",
      }),
      env,
    );
    expect(res.status).toBe(307);
    expect(res.headers.get("location")).toBe(
      "https://github.com/elliothux/wasmoffice-swift.git/git-upload-pack",
    );
  });

  test("redirects bare /wasmoffice.git via 307", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/wasmoffice.git"),
      env,
    );
    expect(res.status).toBe(307);
    expect(res.headers.get("location")).toBe(
      "https://github.com/elliothux/wasmoffice-swift.git",
    );
  });

  test("rejects unsupported methods on /wasmoffice.git with 405", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/wasmoffice.git", {
        method: "DELETE",
      }),
      env,
    );
    expect(res.status).toBe(405);
    expect(res.headers.get("allow")).toBe("GET, HEAD, POST");
  });

  test("rejects path traversal sequences on /wasmoffice.git with 404", async () => {
    const { env } = createStubEnv();
    for (const badPath of [
      "/wasmoffice.git/refs..evil",
      "/wasmoffice.git/foo%5cbar",
      "/wasmoffice.git/foo%00bar",
      "/wasmoffice.git/%E0%A4%A",
    ]) {
      const res = await worker.fetch(
        new Request(`https://wasmoffice.dev${badPath}`),
        env,
      );
      expect(res.status).toBe(404);
      expect(res.headers.get("cache-control")).toBe("no-store");
    }
  });

  test("serves Go 1.25 4-field go-import metadata on /sdk?go-get=1", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/sdk?go-get=1"),
      env,
    );
    expect(res.status).toBe(200);
    expect(res.headers.get("content-type")).toContain("text/html");
    const body = await res.text();
    expect(body).toContain(
      '<meta name="go-import" content="wasmoffice.dev/sdk git https://github.com/elliothux/wasmoffice bindings/go">',
    );
    expect(body).toContain('<meta name="go-source"');
  });

  test("serves Go go-import metadata on subpackages", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/sdk/subpkg?go-get=1"),
      env,
    );
    expect(res.status).toBe(200);
    const body = await res.text();
    expect(body).toContain(
      '<meta name="go-import" content="wasmoffice.dev/sdk git https://github.com/elliothux/wasmoffice bindings/go">',
    );
  });

  test("returns empty body for HEAD /sdk?go-get=1", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/sdk?go-get=1", { method: "HEAD" }),
      env,
    );
    expect(res.status).toBe(200);
    expect(await res.text()).toBe("");
  });

  test("redirects normal browser GET /sdk to pkg.go.dev", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/sdk"),
      env,
    );
    expect(res.status).toBe(302);
    expect(res.headers.get("location")).toBe(
      "https://pkg.go.dev/wasmoffice.dev/sdk",
    );
  });

  test("rejects POST /sdk?go-get=1 with 405", async () => {
    const { env } = createStubEnv();
    const res = await worker.fetch(
      new Request("https://wasmoffice.dev/sdk?go-get=1", { method: "POST" }),
      env,
    );
    expect(res.status).toBe(405);
    expect(res.headers.get("allow")).toBe("GET, HEAD");
  });

  test("keeps versioned /wasmoffice/* assets routed to ASSETS", async () => {
    const { env, seenUrls } = createStubEnv();
    const res = await worker.fetch(
      new Request(
        `https://wasmoffice.dev/wasmoffice/${sdkVersion}/assets.manifest.json`,
      ),
      env,
    );
    expect(res.status).toBe(200);
    expect(seenUrls).toEqual([
      "https://wasmoffice.dev/wasmoffice/assets.manifest.json",
    ]);
  });
});
