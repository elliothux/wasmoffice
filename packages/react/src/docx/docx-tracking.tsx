import { useEffect, useState } from "react";
import { docxRevisionAuthorUnits } from "@wasmoffice/wasm/engine-source";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { DocxTracking as Tracking } from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

export function DocxTracking({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale);
  const [mode, setMode] = useState<Tracking>();
  const [author, setAuthor] = useState("");
  useEffect(() => {
    let active = true;
    controller.run(async () => {
      const value = await editor.review.tracking();
      if (active) {
        setMode(value);
        setAuthor(value.author);
      }
    });
    return () => {
      active = false;
    };
  }, [controller, editor]);
  const toggle = () =>
    controller.run(async () => {
      await editor.review.setTracking(mode?.enabled ? null : author);
      setMode(await editor.review.tracking());
    });
  return (
    <fieldset disabled={disabled || !mode || !!mode.reason}>
      <legend>
        <Icon name="pen" />
        {t.revisionRecording}
      </legend>
      <label>
        {t.revisionRecordingAuthor}
        <input
          type="text"
          maxLength={docxRevisionAuthorUnits}
          value={author}
          disabled={mode?.enabled}
          onChange={(event) => setAuthor(event.currentTarget.value)}
        />
      </label>
      <button
        type="button"
        aria-pressed={mode?.enabled ?? false}
        disabled={!mode?.enabled && !author.trim()}
        onClick={toggle}
      >
        {mode?.enabled ? t.revisionRecordingStop : t.revisionRecordingStart}
      </button>
      {mode?.reason && <p role="status">{mode.reason}</p>}
    </fieldset>
  );
}
