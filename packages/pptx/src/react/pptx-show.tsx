import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { pptxReason } from "../web/presentation-messages.js";
import { useState } from "react";
import {
  pptxCustomShowCount,
  pptxCustomShowNameUnits,
  pptxCustomShowSlides,
} from "@wasmoffice/wasm/engine-source";
import type {
  PresentationEditor,
  PresentationShowLabels,
} from "../web/presentation-editor.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import type { PanelProps } from "./context.js";
import { PptxShowSettings } from "./pptx-show-settings.js";
import { PptxPrintOptions } from "./pptx-print.js";

function showLabels(
  t: ReturnType<typeof messages>,
  locale: string,
): PresentationShowLabels {
  return {
    locale,
    title: t.showTitle,
    current: t.showCurrent,
    next: t.showNext,
    previous: t.showPrevious,
    first: t.showFirst,
    last: t.showLast,
    end: t.showEnd,
    saveInk: t.showSaveInk,
    fullscreen: t.showFullscreen,
    exitFullscreen: t.showExitFullscreen,
    fullscreenUnavailable: t.showFullscreenUnavailable,
    animationsSkipped: t.showAnimationsSkipped,
    presenter: t.showPresenter,
    presenterVisibility: t.showPresenterVisibility,
    notes: t.speakerNotes,
    noNotes: t.showNoNotes,
    noNext: t.showNoNext,
    elapsed: t.showElapsed,
    jump: t.showJump,
    pause: t.showPause,
    resume: t.showResume,
    pen: t.showPen,
    penColor: t.showPenColor,
    clearInk: t.showClearInk,
    mediaTitle: t.showMediaTitle,
    mediaPlay: t.showMediaPlay,
    mediaPause: t.showMediaPause,
    mediaStop: t.showMediaStop,
  };
}

export function PptxPresent({ controller, file, state, disabled }: PanelProps) {
  const t = messages(state.locale);
  const { editor } = file;
  const {
    data: { editView },
    page,
  } = editor.getSnapshot();
  if (editView.kind !== "slide") {
    return (
      <button
        type="button"
        className="wasmoffice-slide-present"
        disabled={disabled}
        onClick={() => controller.run(() => editor.showSlide(editView.slide))}
      >
        <Icon name="undo" />
        <span>{t.pptxReturnToSlide.replace("{page}", String(page + 1))}</span>
      </button>
    );
  }
  return (
    <button
      type="button"
      className="wasmoffice-slide-present"
      disabled={disabled}
      onClick={() =>
        controller.run(() =>
          editor.slideshow.start("current", showLabels(t, state.locale)),
        )
      }
    >
      <Icon name="play" />
      <span>{t.present}</span>
    </button>
  );
}

export function PptxShow({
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
  const t = messages(state.locale);
  const labels = showLabels(t, state.locale);
  const { slide } = editor.getSnapshot().data;
  return (
    <div>
      <PptxShowSettings
        editor={editor}
        controller={controller}
        state={state}
        disabled={disabled}
        labels={labels}
      />
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() => editor.slideshow.start("first", labels))
        }
      >
        <Icon name="play" />
        {t.showFromFirst}
      </button>
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() => editor.slideshow.start("current", labels))
        }
      >
        <Icon name="play" />
        {t.showFromCurrent}
      </button>
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() =>
            editor.slideshow.start("current", labels, { dualScreen: true }),
          )
        }
      >
        {state.locale === "zh-CN" ? "双屏放映" : "Dual-screen slideshow"}
      </button>
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() => editor.slideshow.start("rehearsal", labels))
        }
      >
        {state.locale === "zh-CN"
          ? "\u6392\u7EC3\u8BA1\u65F6"
          : "Rehearse timings"}
      </button>
      <CustomShows
        key={slide}
        editor={editor}
        controller={controller}
        state={state}
        disabled={disabled}
        labels={labels}
      />
      <PptxPrintOptions
        editor={editor}
        controller={controller}
        state={state}
        disabled={disabled}
      />
    </div>
  );
}

function CustomShows({
  editor,
  controller,
  state,
  disabled,
  labels,
}: {
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
  labels: PresentationShowLabels;
}) {
  const t = messages(state.locale),
    query = editor.getSnapshot().data,
    current = query.customShows;
  const [id, setId] = useTargetDraftState(
    query.slide,
    current.items[0]?.id ?? "",
  );
  const item = current.items.find((item) => item.id === id);
  const empty = { name: "", slides: [query.slide] };
  const [newDraft, setNewDraft] = useTargetDraftState(
    JSON.stringify([query.slide, current.items.length]),
    empty,
  );
  const [editDraft, setEditDraft] = useTargetDraftState(
    id,
    item ? { name: item.name, slides: [...item.slides] } : empty,
  );
  const draft = item ? editDraft : newDraft;
  const setDraft = item ? setEditDraft : setNewDraft;
  const { name, slides } = draft;
  const [target, setTarget] = useState(query.slide);
  const apply = (items: typeof current.items) =>
    controller.run(() =>
      editor.editSlides({ action: "customShows", value: items }),
    );
  const move = (index: number, offset: number) => {
    const next = [...slides],
      value = next.splice(index, 1)[0]!;
    next.splice(index + offset, 0, value);
    setDraft({ ...draft, slides: next });
  };
  return (
    <fieldset disabled={disabled}>
      <legend>
        <Icon name="play" />
        {t.customShows}
      </legend>
      <label>
        {t.customShowSelect}
        <select
          aria-label={t.customShowSelect}
          value={id}
          onChange={(event) => {
            const selected = current.items.find(
              (item) => item.id === event.currentTarget.value,
            );
            setId(selected?.id ?? "");
            if (!selected) setNewDraft(empty);
          }}
        >
          <option value="">{t.customShowNew}</option>
          {current.items.map((item) => (
            <option key={item.id} value={item.id}>
              {item.name}
            </option>
          ))}
        </select>
      </label>
      <fieldset disabled={!!current.reason}>
        <form
          onSubmit={(event) => {
            event.preventDefault();
            const value = { id, name, slides };
            apply(
              item
                ? current.items.map((old) => (old.id === id ? value : old))
                : [...current.items, value],
            );
          }}
        >
          <label>
            {t.customShowName}
            <input
              required
              maxLength={pptxCustomShowNameUnits}
              value={name}
              onChange={(event) =>
                setDraft({ ...draft, name: event.currentTarget.value })
              }
            />
          </label>
          <ol>
            {slides.map((slide, index) => (
              <li key={index}>
                <span>
                  {query.slides.find((item) => item.id === slide)?.title ??
                    slide}
                </span>
                <button
                  type="button"
                  disabled={index === 0}
                  onClick={() => move(index, -1)}
                >
                  <Icon name="chevron-up" />
                  {t.customShowEarlier}
                </button>
                <button
                  type="button"
                  disabled={index === slides.length - 1}
                  onClick={() => move(index, 1)}
                >
                  <Icon name="chevron-down" />
                  {t.customShowLater}
                </button>
                <button
                  type="button"
                  onClick={() =>
                    setDraft({
                      ...draft,
                      slides: slides.filter((_, i) => i !== index),
                    })
                  }
                >
                  <Icon name="trash" />
                  {t.customShowRemoveSlide}
                </button>
              </li>
            ))}
          </ol>
          <label>
            {t.customShowSlide}
            <select
              aria-label={t.customShowSlide}
              value={target}
              onChange={(event) => setTarget(event.currentTarget.value)}
            >
              {query.slides.map((slide, index) => (
                <option key={slide.id} value={slide.id}>
                  {index + 1}. {slide.title}
                </option>
              ))}
            </select>
          </label>
          <button
            type="button"
            disabled={slides.length >= pptxCustomShowSlides}
            onClick={() => setDraft({ ...draft, slides: [...slides, target] })}
          >
            <Icon name="plus" />
            {t.customShowAddSlide}
          </button>
          <button
            type="submit"
            disabled={
              !name.trim() ||
              (!item && current.items.length >= pptxCustomShowCount)
            }
          >
            <Icon name="check" />
            {t.customShowApply}
          </button>
        </form>
        <button
          type="button"
          disabled={!item || current.items.length >= pptxCustomShowCount}
          onClick={() => {
            setId("");
            setNewDraft({ name: name + " (2)", slides });
          }}
        >
          <Icon name="copy" />
          {t.customShowCopy}
        </button>
        <button
          type="button"
          disabled={!item}
          onClick={() => apply(current.items.filter((item) => item.id !== id))}
        >
          <Icon name="trash" />
          {t.customShowDelete}
        </button>
      </fieldset>
      <button
        type="button"
        disabled={
          !item ||
          !item.slides.some((id) =>
            query.slides.some((slide) => slide.id === id && !slide.hidden),
          )
        }
        onClick={() =>
          controller.run(() => editor.slideshow.start({ show: id }, labels))
        }
      >
        <Icon name="play" />
        {t.customShowStart}
      </button>
      {current.reason && <p>{pptxReason(state.locale, current.reason)}</p>}
    </fieldset>
  );
}
