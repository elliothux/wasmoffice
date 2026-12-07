import { useEffect, useRef } from "react";
import {
  mountEditor,
  previewErrorMessage,
  type EditorOptions,
  type MountedEditor,
} from "./formats.js";
import "../../packages/ui/src/styles/ui.css?inline";
import { refreshEditorStyles } from "../../packages/ui/src/editor-style.js";

// Keep the mounted session while React refreshes the SDK's UI components.
if (import.meta.hot) {
  import.meta.hot.accept("./formats.js", () => {});
  import.meta.hot.accept(
    "../../packages/ui/src/styles/ui.css?inline",
    (module) => {
      const css: unknown = module?.default;
      if (typeof css !== "string") return;
      refreshEditorStyles(document, css);
    },
  );
}

export function EditorHost({
  options,
  onReady,
  onError,
}: {
  options: EditorOptions;
  onReady: (editor: MountedEditor | undefined) => void;
  onError: (error: string) => void;
}) {
  const container = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!container.current) return;
    const abort = new AbortController();
    let mounted: MountedEditor | undefined;
    const element = container.current;
    void Promise.resolve()
      .then(() => {
        abort.signal.throwIfAborted();
        return mountEditor(element, { ...options, signal: abort.signal });
      })
      .then(async (editor) => {
        if (abort.signal.aborted) {
          await editor.dispose();
          return;
        }
        mounted = editor;
        onReady(editor);
      })
      .catch(async (error) => {
        if (abort.signal.aborted) return;
        const message = await previewErrorMessage(options.format, error);
        if (!abort.signal.aborted) onError(message);
      });
    return () => {
      abort.abort();
      onReady(undefined);
      void mounted?.dispose().catch((error) => onError(String(error)));
    };
  }, [options, onReady, onError]);
  return <div id="editor" ref={container} />;
}
