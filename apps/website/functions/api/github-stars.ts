interface GitHubRepoResponse {
  stargazers_count?: unknown;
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
    const res = await fetch("https://api.github.com/repos/elliothux/wasmoffice", {
      headers,
    });
    if (!res.ok) {
      return Response.json(
        { stars: null },
        {
          headers: { "cache-control": "public, max-age=300" },
          status: 200,
        },
      );
    }
    const data = (await res.json()) as GitHubRepoResponse;
    const count =
      typeof data.stargazers_count === "number" &&
      Number.isInteger(data.stargazers_count) &&
      data.stargazers_count >= 0
        ? data.stargazers_count
        : null;
    return Response.json(
      { stars: count },
      { headers: { "cache-control": "public, max-age=3600" } },
    );
  } catch {
    return Response.json(
      { stars: null },
      { headers: { "cache-control": "public, max-age=300" } },
    );
  }
}
