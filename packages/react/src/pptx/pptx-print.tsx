import { useEffect, useRef, useState } from "react";
import type { PptxPrintPaper, PresentationEditor } from "@wasmoffice/pptx/web";
import type { EditorController, UiSnapshot } from "./context.js";

const layouts = [1, 2, 3, 4, 6, 9] as const;

export function PptxPrintOptions({
  editor,
  controller,
  state,
  disabled,
}: {
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}) {
  const chinese = state.locale === "zh-CN";
  const [mode, setMode] = useState<PptxPrintPaper["mode"]>("handout");
  const [perPage, setPerPage] = useState<PptxPrintPaper["perPage"]>(3);
  const [order, setOrder] = useState<PptxPrintPaper["order"]>("horizontal");
  const [orientation, setOrientation] =
    useState<PptxPrintPaper["orientation"]>("portrait");
  const [paper, setPaper] = useState("a4");
  const [hidden, setHidden] = useState(false);
  const [bytes, setBytes] = useState<Uint8Array>();
  const [url, setUrl] = useState<string>();
  const request = useRef(0);
  useEffect(() => {
    if (!bytes) {
      setUrl(undefined);
      return;
    }
    const next = URL.createObjectURL(
      new Blob([new Uint8Array(bytes).buffer], { type: "application/pdf" }),
    );
    setUrl(next);
    return () => URL.revokeObjectURL(next);
  }, [bytes]);
  const title = chinese ? "\u6253\u5370\u5E03\u5C40" : "Print layout";
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        const pending = ++request.current;
        controller.run(async () => {
          const result = await editor.exportPdf(true, hidden, undefined, {
            mode,
            perPage: mode === "notes" ? 1 : perPage,
            order,
            orientation,
            width: paper === "a4" ? 595.28 : 612,
            height: paper === "a4" ? 841.89 : 792,
            margin: 36,
          });
          if (pending === request.current) setBytes(result.bytes);
        });
      }}
    >
      <fieldset
        disabled={disabled}
        onChange={() => {
          request.current++;
          setBytes(undefined);
        }}
      >
        <legend>{title}</legend>
        <label>
          {chinese ? "\u7248\u5F0F" : "Layout"}
          <select
            aria-label={chinese ? "\u7248\u5F0F" : "Layout"}
            value={mode}
            onChange={(event) =>
              setMode(
                event.currentTarget.value === "notes" ? "notes" : "handout",
              )
            }
          >
            <option value="handout">
              {chinese ? "\u8BB2\u4E49" : "Handouts"}
            </option>
            <option value="notes">
              {chinese ? "\u5907\u6CE8\u9875" : "Notes pages"}
            </option>
          </select>
        </label>
        {mode === "handout" && (
          <>
            <label>
              {chinese
                ? "\u6BCF\u9875\u5E7B\u706F\u7247\u6570"
                : "Slides per page"}
              <select
                aria-label={
                  chinese
                    ? "\u6BCF\u9875\u5E7B\u706F\u7247\u6570"
                    : "Slides per page"
                }
                value={perPage}
                onChange={(event) =>
                  setPerPage(
                    layouts.find(
                      (count) => String(count) === event.currentTarget.value,
                    ) ?? 3,
                  )
                }
              >
                {layouts.map((count) => (
                  <option key={count}>{count}</option>
                ))}
              </select>
            </label>
            <label>
              {chinese ? "\u6392\u5217\u987A\u5E8F" : "Page order"}
              <select
                aria-label={chinese ? "\u6392\u5217\u987A\u5E8F" : "Page order"}
                value={order}
                onChange={(event) =>
                  setOrder(
                    event.currentTarget.value === "vertical"
                      ? "vertical"
                      : "horizontal",
                  )
                }
              >
                <option value="horizontal">
                  {chinese ? "\u5148\u6A2A\u540E\u7AD6" : "Across rows"}
                </option>
                <option value="vertical">
                  {chinese ? "\u5148\u7AD6\u540E\u6A2A" : "Down columns"}
                </option>
              </select>
            </label>
          </>
        )}
        <label>
          {chinese ? "\u7EB8\u5F20\u65B9\u5411" : "Orientation"}
          <select
            aria-label={chinese ? "\u7EB8\u5F20\u65B9\u5411" : "Orientation"}
            value={orientation}
            onChange={(event) =>
              setOrientation(
                event.currentTarget.value === "landscape"
                  ? "landscape"
                  : "portrait",
              )
            }
          >
            <option value="portrait">
              {chinese ? "\u7EB5\u5411" : "Portrait"}
            </option>
            <option value="landscape">
              {chinese ? "\u6A2A\u5411" : "Landscape"}
            </option>
          </select>
        </label>
        <label>
          {chinese ? "\u7EB8\u5F20\u5C3A\u5BF8" : "Paper size"}
          <select
            aria-label={chinese ? "\u7EB8\u5F20\u5C3A\u5BF8" : "Paper size"}
            value={paper}
            onChange={(event) => setPaper(event.currentTarget.value)}
          >
            <option value="a4">A4</option>
            <option value="letter">Letter</option>
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={hidden}
            onChange={(event) => setHidden(event.currentTarget.checked)}
          />
          {chinese
            ? "\u5305\u542B\u9690\u85CF\u5E7B\u706F\u7247"
            : "Include hidden slides"}
        </label>
        <button type="submit">
          {chinese ? "\u9884\u89C8 PDF" : "Preview PDF"}
        </button>
      </fieldset>
      {url && (
        <>
          <a
            href={url}
            download={mode === "notes" ? "notes.pdf" : "handouts.pdf"}
          >
            {chinese ? "\u4E0B\u8F7D PDF" : "Download PDF"}
          </a>
          <iframe src={url} title={title} width="100%" height={360} />
        </>
      )}
    </form>
  );
}
