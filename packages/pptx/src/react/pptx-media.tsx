import { pptxReason } from "../web/presentation-messages.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import {
  preparePresentationFile,
  preparePresentationMedia,
} from "../web/pptx.js";
import { memoryMediaBytes, storedMediaBytes } from "../core/pptx-media.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { pptxMediaVolumeMax } from "@wasmoffice/wasm/engine-source";
import { useEffect, useRef, useState } from "react";
import type { PptxMediaPlayback } from "../web/pptx.js";
import { Icon } from "@wasmoffice/ui/icons";

const volumeUnitsPerPercent = pptxMediaVolumeMax / 100;

export function PptxMedia({
  controller,
  state,
  editor,
  disabled,
  validGeometry,
  box,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
  validGeometry: boolean;
  box: { x: number; y: number; width: number; height: number };
}) {
  const t = messages(state.locale),
    query = editor.query,
    selected = query.objects.find(
      (object) => object.id === query.selection.object,
    );
  const [fill, setFill] = useState(false);
  const fillReason =
    query.selection.mode !== "object" || query.selection.objects.length !== 1
      ? t.selectMediaPlaceholder
      : (selected?.mediaFillReason ?? t.selectMediaPlaceholder);
  const events = useRef<AbortController | null>(null);
  useEffect(() => {
    const active = new AbortController();
    events.current = active;
    return () => active.abort();
  }, [editor]);
  return (
    <fieldset
      disabled={
        disabled || !!query.readOnlyReason || query.editView.kind !== "slide"
      }
    >
      <legend>
        <Icon name="play" />
        {t.insertMedia}
      </legend>
      <label>
        <input
          type="checkbox"
          checked={fill}
          onChange={(event) => setFill(event.currentTarget.checked)}
        />
        {t.fillMediaPlaceholder}
      </label>
      {fill && fillReason && <p>{pptxReason(state.locale, fillReason)}</p>}
      <label>
        <Icon name="upload" />
        {t.mediaFile}
        <input
          type="file"
          disabled={fill ? !!fillReason : !validGeometry}
          accept=".mp3,.wav,.mp4,.m4a,.webm,audio/mpeg,audio/wav,audio/mp4,audio/webm,video/mp4,video/webm"
          onChange={(event) => {
            const file = event.currentTarget.files?.[0];
            event.currentTarget.value = "";
            if (!file) return;
            const revision = editor.query.revision,
              slide = editor.query.slide,
              selection = JSON.stringify(editor.query.selection),
              signal = events.current?.signal;
            controller.run(async () => {
              const memory = Math.min(
                editor.inputLimits.mediaBytes,
                memoryMediaBytes,
              );
              if (!file.size || file.size > storedMediaBytes)
                throw new Error(t.mediaInputLimit);
              if (file.size > memory && file.size <= memoryMediaBytes)
                throw new Error(t.mediaInputLimit);
              const external = file.size > memoryMediaBytes;
              const bytes = external
                ? undefined
                : new Uint8Array(await file.arrayBuffer());
              const prepared = bytes
                ? await preparePresentationMedia(
                    bytes,
                    editor.inputLimits,
                    signal,
                  )
                : await preparePresentationFile(
                    file,
                    editor.inputLimits,
                    signal,
                  );
              if (
                editor.query.revision !== revision ||
                editor.query.slide !== slide ||
                (fill && JSON.stringify(editor.query.selection) !== selection)
              )
                throw new Error(t.mediaTargetChanged);
              if (bytes) {
                await editor.editObjects(
                  fill
                    ? { action: "fillMedia", bytes, ...prepared }
                    : { action: "insertMedia", bytes, ...prepared, ...box },
                );
                return;
              }
              await editor.editObjects(
                fill
                  ? { action: "fillExternalMedia", file, ...prepared }
                  : {
                      action: "insertExternalMedia",
                      file,
                      ...prepared,
                      ...box,
                    },
              );
            });
          }}
        />
      </label>
      <p>{t.mediaInsertHint}</p>
      {query.mediaPlayback.value && (
        <MediaPlayback
          key={
            query.selection.object + JSON.stringify(query.mediaPlayback.value)
          }
          value={query.mediaPlayback.value}
          controller={controller}
          editor={editor}
          state={state}
        />
      )}
      {query.objects.find((object) => object.id === query.selection.object)
        ?.media &&
        query.mediaPlayback.reason && (
          <p>{pptxReason(state.locale, query.mediaPlayback.reason)}</p>
        )}
      {query.objects
        .filter((object) => object.media)
        .map((object) => (
          <p key={object.id}>
            {object.name}:{" "}
            {pptxReason(state.locale, object.media!.reason) ||
              object.media!.contentType}
          </p>
        ))}
    </fieldset>
  );
}

function MediaPlayback({
  value,
  controller,
  editor,
  state,
}: {
  value: PptxMediaPlayback;
  controller: EditorController;
  editor: PresentationEditor;
  state: UiSnapshot;
}) {
  const [draft, setDraft] = useState(value),
    t = messages(state.locale);
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() =>
          editor.editObjects({ action: "mediaPlayback", value: draft }),
        );
      }}
    >
      <label>
        <input
          type="checkbox"
          checked={draft.loop}
          onChange={(event) =>
            setDraft({ ...draft, loop: event.currentTarget.checked })
          }
        />
        {t.mediaLoop}
      </label>
      <label>
        {t.mediaVolume}
        <input
          type="number"
          required
          min={0}
          max={100}
          step={1 / volumeUnitsPerPercent}
          value={
            Number.isFinite(draft.volume)
              ? draft.volume / volumeUnitsPerPercent
              : ""
          }
          onChange={(event) =>
            setDraft({
              ...draft,
              volume: Math.round(
                event.currentTarget.valueAsNumber * volumeUnitsPerPercent,
              ),
            })
          }
        />
      </label>
      <label>
        <input
          type="checkbox"
          checked={draft.mute}
          onChange={(event) =>
            setDraft({ ...draft, mute: event.currentTarget.checked })
          }
        />
        {t.mediaMute}
      </label>
      <button type="submit">
        <Icon name="check" />
        {t.mediaPlaybackApply}
      </button>
    </form>
  );
}
