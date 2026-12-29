import { DocumentError } from "@wasmoffice/wasm";
import {
  resolveBrowserResources,
  type EditorResourceInput,
} from "@wasmoffice/wasm/assets";
import { initializeFontPull } from "@wasmoffice/web-core/connection";
import {
  mountWebHost,
  type MountedWebEditor,
  type WebEditorMountOptions,
} from "@wasmoffice/web-core/web-host";
import { FoundationClient } from "./foundation.js";
import { DocumentEditor } from "./editor.js";

export type DocxWebDocument = Uint8Array | File | { readonly blank: true };

async function readInputBytes(
  input: DocxWebDocument,
  maxBytes: number,
): Promise<Uint8Array | null> {
  if ("blank" in input) return null;
  if (input instanceof Uint8Array) {
    if (input.byteLength > maxBytes) {
      throw new DocumentError(
        "limit-exceeded",
        `Document input exceeds ${maxBytes}-byte budget`,
        "",
        -1,
        "open",
      );
    }
    return Uint8Array.from(input);
  }
  if (input.size > maxBytes) {
    throw new DocumentError(
      "limit-exceeded",
      `Document input exceeds ${maxBytes}-byte budget`,
      "",
      -1,
      "open",
    );
  }
  return new Uint8Array(await input.arrayBuffer());
}

/** Mount a framework-free DOCX editor without React or `@wasmoffice/ui`. */
export function mountWebEditor(
  container: HTMLElement,
  options: Omit<WebEditorMountOptions<DocxWebDocument>, "resources"> & {
    readonly resources?: EditorResourceInput;
  },
): Promise<MountedWebEditor<DocumentEditor, DocxWebDocument>> {
  return mountWebHost(container, options, {
    format: "docx",
    async prepare(document, surface, signal) {
      const resources = await resolveBrowserResources(
        "docx",
        options.resources,
        signal,
      );
      const client = await FoundationClient.open(
        resources.engine,
        resources.workerUrl,
        signal,
      );
      try {
        const budget = await client.defaultBudget();
        const bytes = await readInputBytes(document, budget.fileBytes);
        if (bytes === null) {
          await client.execute({ operation: "createDocx", budget });
        } else {
          await client.execute({ operation: "openDocx", bytes, budget });
        }
        await initializeFontPull(
          client,
          {
            ...(resources.fontSources !== undefined
              ? { fontSources: resources.fontSources }
              : {}),
            ...(resources.fontsManifestUrl !== undefined
              ? { fontsManifestUrl: resources.fontsManifestUrl }
              : {}),
            ...(resources.bundledFontsManifestSha256 !== undefined
              ? {
                  bundledFontsManifestSha256:
                    resources.bundledFontsManifestSha256,
                }
              : {}),
          },
          resources.fonts,
          signal,
        );
        const editor = await DocumentEditor.create(surface, client, signal);
        return {
          editor,
          getSnapshot: () => editor.getSnapshot(),
          subscribe: (listener) => editor.subscribe(listener),
          save: () => editor.saveDocx(),
          undo: (verify) => editor.undo(verify),
          redo: (verify) => editor.redo(verify),
          copy: () => editor.copy(),
          isReplaying: () => client.isReplaying,
          queryReadOnly: async <R = unknown>(
            command: Readonly<Record<string, unknown>>,
          ): Promise<R> => {
            const raw = await client.execute(
              command as Parameters<typeof client.execute>[0],
            );
            return raw as R;
          },
          reveal: (location, revealOptions) =>
            editor.reveal(location, revealOptions),
          transaction: async (label, fn, hooks) => {
            const result = await client.transaction(label, fn, {
              revision: editor.getSnapshot().revision,
              ...(hooks?.trackingAuthor !== undefined
                ? { trackingAuthor: hooks.trackingAuthor }
                : {}),
              ...(hooks?.trackingDate !== undefined
                ? { trackingDate: hooks.trackingDate }
                : {}),
              ...(hooks?.onBeforeCommand !== undefined
                ? { onBeforeCommand: hooks.onBeforeCommand }
                : {}),
              ...(hooks?.onCommit !== undefined
                ? { onCommit: hooks.onCommit }
                : {}),
            });
            if (result.committed && result.changed) await editor.resume();
            return result;
          },
          previewTransaction: (label, fn, hooks) =>
            client.previewTransaction(label, fn, {
              revision: editor.getSnapshot().revision,
              ...(hooks?.trackingAuthor !== undefined
                ? { trackingAuthor: hooks.trackingAuthor }
                : {}),
              ...(hooks?.trackingDate !== undefined
                ? { trackingDate: hooks.trackingDate }
                : {}),
              ...(hooks?.onBeforeCommand !== undefined
                ? { onBeforeCommand: hooks.onBeforeCommand }
                : {}),
              ...(hooks?.onCommit !== undefined
                ? { onCommit: hooks.onCommit }
                : {}),
            }),
          commitPreview: async (preview, hooks) => {
            const result = await client.commitPreview(preview, {
              revision: editor.getSnapshot().revision,
              ...(hooks?.onBeforeCommand !== undefined
                ? { onBeforeCommand: hooks.onBeforeCommand }
                : {}),
              ...(hooks?.onCommit !== undefined
                ? { onCommit: hooks.onCommit }
                : {}),
            });
            if (result.committed && result.changed) await editor.resume();
            return result;
          },
          dispose: async () => {
            await editor.dispose();
            client.dispose();
          },
        };
      } catch (error) {
        client.dispose();
        throw error;
      }
    },
  });
}
