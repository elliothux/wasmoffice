import { DocumentError } from "@wasmoffice/wasm/abi/session";
import {
  pptxFindOptions,
  type PptxFindOptions,
  type PptxSearchResult,
  type PptxQuery,
  type PptxSelection,
} from "../core/pptx.js";
import type { EditorSnapshot } from "@wasmoffice/web-core/editor-state";
import type { PptxClient } from "./pptx.js";

export interface PresentationSearchResult extends PptxSearchResult {
  documentId: string;
  slide: string;
  text: string;
  options: PptxFindOptions;
}

export function createPresentationSearch(host: {
  client(): PptxClient;
  profile(): Record<string, string>;
  snapshot(): EditorSnapshot<PptxQuery>;
  run<T>(action: () => Promise<T>): Promise<T>;
  read<T>(action: () => Promise<T>): Promise<T>;
  select(selection: PptxSelection): Promise<void>;
  changed(state: PptxQuery): Promise<void>;
}) {
  return {
    find: (text: string, options: PptxFindOptions = {}) =>
      host.read(() => {
        const { data, documentId } = host.snapshot();
        return findPresentation(host.client(), data, documentId, text, options);
      }),
    selectMatch: (result: PresentationSearchResult, index: number) =>
      host.run(() =>
        host.select(presentationMatchSelection(result, host.snapshot(), index)),
      ),
    replaceMatches: (
      result: PresentationSearchResult,
      replacement: string,
      index?: number,
    ) =>
      host.run(async () =>
        host.changed(
          await replacePresentationMatches(
            host.client(),
            result,
            host.snapshot(),
            host.profile(),
            replacement,
            index,
          ),
        ),
      ),
  };
}

export async function findPresentation(
  client: PptxClient,
  state: PptxQuery,
  documentId: string,
  text: string,
  options: PptxFindOptions,
): Promise<PresentationSearchResult> {
  options = pptxFindOptions(options);
  return {
    ...(await client.execute({
      operation: "findPptx",
      revision: state.revision,
      slide: state.slide,
      text,
      options,
    })),
    documentId,
    slide: state.slide,
    text,
    options,
  };
}

export function replacePresentationMatches(
  client: PptxClient,
  result: PresentationSearchResult,
  snapshot: EditorSnapshot,
  profile: Record<string, string>,
  replacement: string,
  index?: number,
): Promise<PptxQuery> {
  checkPresentationSearch(result, snapshot, index);
  return client.execute({
    operation: "replacePptxMatches",
    revision: result.revision,
    slide: result.slide,
    text: result.text,
    options: result.options,
    replacement,
    profile,
    ...(index === undefined ? {} : { index }),
  });
}

export function checkPresentationSearch(
  result: PresentationSearchResult,
  snapshot: EditorSnapshot,
  index?: number,
): void {
  if (
    result.documentId !== snapshot.documentId ||
    result.revision !== snapshot.revision
  )
    throw new DocumentError(
      "stale-search",
      "Document changed; find again before using this result",
      "",
      -1,
    );
  if (
    index !== undefined &&
    (!Number.isInteger(index) || !result.matches[index])
  )
    throw new Error("Search match is missing");
}

export function presentationMatchSelection(
  result: PresentationSearchResult,
  snapshot: EditorSnapshot,
  index: number,
): PptxSelection {
  checkPresentationSearch(result, snapshot, index);
  const match = result.matches[index]!;
  return {
    slide: match.slide,
    object: match.object,
    objects: [match.object],
    mode: match.reason ? "object" : "text",
    anchor: match.anchor,
    focus: match.focus,
  };
}
