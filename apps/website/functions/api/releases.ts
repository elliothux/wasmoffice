interface GitHubReleaseItem {
  tag_name?: unknown;
  name?: unknown;
  published_at?: unknown;
  html_url?: unknown;
}

export async function onRequestGet(context: {
  env: { GITHUB_TOKEN?: string };
}): Promise<Response> {
  const headers: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "User-Agent": "wasmoffice-website",
  };
  if (context.env.GITHUB_TOKEN) {
    headers.Authorization = `Bearer ${context.env.GITHUB_TOKEN}`;
  }

  try {
    const res = await fetch(
      "https://api.github.com/repos/elliothux/wasmoffice/releases?per_page=5",
      { headers },
    );
    if (!res.ok) {
      return Response.json(
        { releases: [] },
        { headers: { "cache-control": "public, max-age=300" } },
      );
    }
    const raw = (await res.json()) as unknown;
    if (!Array.isArray(raw)) {
      return Response.json(
        { releases: [] },
        { headers: { "cache-control": "public, max-age=300" } },
      );
    }
    const releases = raw.flatMap((entry: unknown) => {
      if (typeof entry !== "object" || entry === null) return [];
      const item = entry as GitHubReleaseItem;
      if (typeof item.tag_name !== "string" || typeof item.html_url !== "string") {
        return [];
      }
      return [
        {
          tag: item.tag_name,
          name: typeof item.name === "string" ? item.name : item.tag_name,
          publishedAt:
            typeof item.published_at === "string" ? item.published_at : null,
          url: item.html_url,
        },
      ];
    });
    return Response.json(
      { releases },
      { headers: { "cache-control": "public, max-age=3600" } },
    );
  } catch {
    return Response.json(
      { releases: [] },
      { headers: { "cache-control": "public, max-age=300" } },
    );
  }
}
