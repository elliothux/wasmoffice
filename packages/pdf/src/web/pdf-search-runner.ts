import type { PdfQuery, PdfSearch } from "../core/pdf.js";

const pdfSearchTextUnits = 1024;
import type { PdfMatch } from "./pdf-viewer-state.js";

const searchPublishIntervalMs = 100;

export interface PdfSearchHost {
  getState(): PdfQuery;
  isStopped(): boolean;
  searchPage(
    revision: number,
    page: string,
    query: string,
    signal: AbortSignal,
  ): Promise<PdfSearch>;
  publish(): void;
}

export class PdfSearchRunner {
  matches: PdfMatch[] = [];
  searchQuery = "";
  matchIndex = -1;
  searching = false;
  searchPage = 0;
  searchId = 0;
  private request: AbortController | undefined;

  invalidate(): void {
    this.searchId++;
    this.request?.abort();
    this.request = undefined;
  }

  cancel(publish: () => void): void {
    this.invalidate();
    if (!this.searching) return;
    this.searching = false;
    this.searchPage = 0;
    publish();
  }

  reset(publish: () => void): void {
    this.invalidate();
    this.matches = [];
    this.searchQuery = "";
    this.matchIndex = -1;
    this.searching = false;
    this.searchPage = 0;
    publish();
  }

  retain(pages: readonly { id: string }[], publish: () => void): void {
    const valid = new Set(pages.map((page) => page.id));
    this.matches = this.matches.filter((match) => valid.has(match.page));
    if (!this.matches.length) this.matchIndex = -1;
    else if (this.matchIndex >= this.matches.length)
      this.matchIndex = this.matches.length - 1;
    publish();
  }

  async run(
    host: PdfSearchHost,
    query: string,
  ): Promise<{ complete: boolean; matches: PdfMatch[] }> {
    if (!query || query.length > pdfSearchTextUnits) {
      throw new Error(
        `Search requires 1 through ${pdfSearchTextUnits} UTF-16 units`,
      );
    }
    this.invalidate();
    const id = this.searchId;
    const request = new AbortController();
    this.request = request;
    const initial = host.getState();
    const revision = initial.revision;
    const pages = initial.pages.map((page) => page.id);
    const matches: PdfMatch[] = [];
    this.matches = [];
    this.searchQuery = query;
    this.matchIndex = -1;
    this.searching = true;
    this.searchPage = 0;
    host.publish();

    let complete = true;
    let lastPublish = performance.now();
    try {
      for (const [index, page] of pages.entries()) {
        if (
          id !== this.searchId ||
          host.isStopped() ||
          host.getState().revision !== revision
        ) {
          return { complete: false, matches: [...matches] };
        }
        const result = await host.searchPage(
          revision,
          page,
          query,
          request.signal,
        );
        if (
          id !== this.searchId ||
          host.isStopped() ||
          host.getState().revision !== revision
        ) {
          return { complete: false, matches: [...matches] };
        }
        if (matches.length + result.hits.length > 10000) {
          throw new Error(
            "Viewer search results exceed 10000; use a narrower query",
          );
        }
        const hadMatches = matches.length > 0;
        matches.push(
          ...result.hits.map((hit) => ({
            page,
            start: hit.start,
            end: hit.end,
          })),
        );
        complete &&= result.complete;
        this.matches = [...matches];
        this.searchPage = index + 1;
        const firstHit = !hadMatches && matches.length > 0;
        const now = performance.now();
        if (
          firstHit ||
          index + 1 === pages.length ||
          now - lastPublish >= searchPublishIntervalMs
        ) {
          host.publish();
          lastPublish = now;
        }
      }
      return { complete, matches };
    } catch (error) {
      if (request.signal.aborted) return { complete: false, matches };
      throw error;
    } finally {
      if (this.request === request) this.request = undefined;
      if (id === this.searchId && this.searching) {
        this.searching = false;
        this.searchPage = 0;
        if (!host.isStopped()) host.publish();
      }
    }
  }
}
