import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { pptxReason } from "../web/presentation-messages.js";
import { useLayoutEffect, useRef, useState } from "react";
import { pptxSlideAnimationCount } from "@wasmoffice/wasm/engine-source";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxAnimation } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

interface AnimationPanelProps {
  editor: PresentationEditor;
  controller: EditorController;
  state: UiSnapshot;
  disabled: boolean;
}

export function PptxAnimations({
  editor,
  controller,
  state,
  disabled,
}: AnimationPanelProps) {
  const t = messages(state.locale),
    query = editor.query,
    current = query.animations;
  const list = useRef<HTMLOListElement>(null);
  const [focus, setFocus] = useState<{
    index: number;
    direction: number;
    source: HTMLButtonElement;
  }>();
  const [edited, setEdited] = useState<{ index: number; revision: number }>();
  const editing =
    edited?.revision === query.revision ? edited.index : undefined;
  useLayoutEffect(() => {
    if (!focus || disabled) return;
    setFocus(undefined);
    const row = list.current?.children[focus.index];
    const root = list.current?.getRootNode();
    if (!(root instanceof ShadowRoot || root instanceof Document)) return;
    const active = root.activeElement;
    if (active && active !== document.body && active !== focus.source) return;
    const button =
      row?.querySelector<HTMLButtonElement>(
        `button[data-move="${focus.direction}"]:enabled`,
      ) ?? row?.querySelector<HTMLButtonElement>("button[data-move]:enabled");
    button?.focus();
  }, [disabled, focus]);
  const names = {
    appear: t.animationAppear,
    disappear: t.animationDisappear,
    fadeIn: t.animationFadeIn,
    fadeOut: t.animationFadeOut,
    scale: t.animationScale,
    rotate: t.animationRotate,
    move: t.animationMove,
    flyIn: t.animationFlyIn,
    flyOut: t.animationFlyOut,
    mediaPlay: t.animationMediaPlay,
    mediaPause: t.animationMediaPause,
    mediaStop: t.animationMediaStop,
  };
  const edit = (items: PptxAnimation[]) =>
    editor.editSlides(
      { action: "animations", value: items },
      query.slide,
      query.revision,
    );
  const apply = (items: PptxAnimation[]) => controller.run(() => edit(items));
  const move = (
    index: number,
    direction: number,
    source: HTMLButtonElement,
  ) => {
    const items = [...current.items],
      next = index + direction;
    const item = items.splice(index, 1)[0]!;
    items.splice(next, 0, item);
    controller.run(async () => {
      try {
        await edit(items);
      } catch (error) {
        setFocus({ index, direction, source });
        throw error;
      }
      setFocus({ index: next, direction, source });
    });
  };
  return (
    <fieldset disabled={disabled || !!current.reason}>
      <legend>
        <Icon name="sparkles" />
        {t.animations}
      </legend>
      <ol ref={list}>
        {current.items.map((item, index) => (
          <li key={index}>
            <span>
              {query.objects.find((target) => target.id === item.object)
                ?.name ?? item.object}
              : {names[item.kind]}
            </span>
            <button
              type="button"
              onClick={() => setEdited({ index, revision: query.revision })}
            >
              <Icon name="pen" />
              {t.animationEdit}
            </button>
            <button
              type="button"
              disabled={index === 0}
              data-move={-1}
              onClick={(event) => move(index, -1, event.currentTarget)}
            >
              <Icon name="chevron-up" />
              {t.animationEarlier}
            </button>
            <button
              type="button"
              disabled={index === current.items.length - 1}
              data-move={1}
              onClick={(event) => move(index, 1, event.currentTarget)}
            >
              <Icon name="chevron-down" />
              {t.animationLater}
            </button>
            <button
              type="button"
              onClick={() => apply(current.items.filter((_, i) => i !== index))}
            >
              <Icon name="trash" />
              {t.animationRemove}
            </button>
          </li>
        ))}
      </ol>
      <AnimationForm
        key={editing ?? "add"}
        query={query}
        t={t}
        chinese={state.locale === "zh-CN"}
        editing={editing}
        apply={apply}
        cancel={() => setEdited(undefined)}
      />
      {current.reason && <p>{pptxReason(state.locale, current.reason)}</p>}
    </fieldset>
  );
}

function AnimationForm({
  query,
  t,
  chinese,
  editing,
  apply,
  cancel,
}: {
  query: PresentationEditor["query"];
  t: ReturnType<typeof messages>;
  chinese: boolean;
  editing: number | undefined;
  apply(items: PptxAnimation[]): void;
  cancel(): void;
}) {
  const current = query.animations,
    initial = editing === undefined ? undefined : current.items[editing];
  const targets = query.objects.filter(
    (object) =>
      !!object.geometry &&
      !object.parent &&
      ["shape", "image"].includes(object.kind) &&
      object.id.startsWith(`${query.slide}#`),
  );
  const identity = `${query.slide}:${editing ?? "add"}`;
  const [chosenObject, setObject] = useTargetDraftState(
    identity,
    initial?.object,
  );
  const object =
    chosenObject ??
    targets.find((target) => target.id === query.selection.object)?.id ??
    targets[0]?.id ??
    "";
  const playback = targets.find((target) => target.id === object)?.media;
  const [kind, setKind] = useTargetDraftState<PptxAnimation["kind"]>(
    identity,
    initial?.kind ?? "appear",
  );
  const [trigger, setTrigger] = useTargetDraftState<PptxAnimation["trigger"]>(
    identity,
    initial?.trigger ?? "click",
  );
  const [delay, setDelay] = useTargetDraftState(identity, initial?.delay ?? 0);
  const [duration, setDuration] = useTargetDraftState(
    identity,
    initial && initial.duration > 1 ? initial.duration : 1000,
  );
  const [repeat, setRepeat] = useTargetDraftState(
    identity,
    initial?.repeat ?? 1,
  );
  const [params, setParams] = useTargetDraftState<number[]>(
    identity,
    initial?.path ? [100, 0] : (initial?.params ?? []),
  );
  const [path, setPath] = useTargetDraftState(identity, initial?.path ?? "");
  const motionPath = kind === "move" ? path.trim() : "";
  const media = kind.startsWith("media");
  const timed = kind !== "appear" && kind !== "disappear" && !media;
  const flight = kind === "flyIn" || kind === "flyOut";
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        const value: PptxAnimation = {
          object,
          kind,
          trigger,
          delay,
          duration: timed ? duration : 1,
          repeat: timed ? repeat : 1,
          params: motionPath ? [] : params,
          ...(motionPath ? { path: motionPath } : {}),
        };
        apply(
          editing === undefined
            ? [...current.items, value]
            : current.items.map((item, index) =>
                index === editing ? value : item,
              ),
        );
      }}
    >
      <label>
        {t.animationTarget}
        <select
          aria-label={t.animationTarget}
          value={object}
          onChange={(event) => setObject(event.currentTarget.value)}
        >
          {targets.map((target) => (
            <option key={target.id} value={target.id}>
              {target.name}
            </option>
          ))}
        </select>
      </label>
      <label>
        {t.animationEffect}
        <select
          aria-label={t.animationEffect}
          value={kind}
          onChange={(event) => {
            const value = event.currentTarget.value;
            if (
              value === "appear" ||
              value === "disappear" ||
              value === "fadeIn" ||
              value === "fadeOut" ||
              value === "scale" ||
              value === "rotate" ||
              value === "move" ||
              value === "flyIn" ||
              value === "flyOut" ||
              value === "mediaPlay" ||
              value === "mediaPause" ||
              value === "mediaStop"
            ) {
              setKind(value);
              setParams(
                value === "scale"
                  ? [150, 150]
                  : value === "rotate"
                    ? [90]
                    : value === "move"
                      ? [100, 0]
                      : value === "flyIn" || value === "flyOut"
                        ? [8]
                        : [],
              );
            }
          }}
        >
          <option value="appear">{t.animationAppear}</option>
          <option value="disappear">{t.animationDisappear}</option>
          <option value="fadeIn">{t.animationFadeIn}</option>
          <option value="fadeOut">{t.animationFadeOut}</option>
          <option value="scale">{t.animationScale}</option>
          <option value="rotate">{t.animationRotate}</option>
          <option value="move">{t.animationMove}</option>
          <option value="flyIn">{t.animationFlyIn}</option>
          <option value="flyOut">{t.animationFlyOut}</option>
          <option value="mediaPlay">{t.animationMediaPlay}</option>
          <option value="mediaPause">{t.animationMediaPause}</option>
          <option value="mediaStop">{t.animationMediaStop}</option>
        </select>
      </label>
      {kind === "move" && (
        <label>
          {chinese ? "运动路径" : "Motion path"}
          <input
            type="text"
            maxLength={8192}
            value={path}
            placeholder="M 0 0 C 0 0.2 0.2 0.2 0.2 0 E"
            onChange={(event) => setPath(event.currentTarget.value)}
          />
        </label>
      )}
      {motionPath ? null : flight ? (
        <label>
          {t.animationDirection}
          <select
            aria-label={t.animationDirection}
            value={params[0]}
            onChange={(event) => setParams([Number(event.currentTarget.value)])}
          >
            <option value={8}>{t.flightLeft}</option>
            <option value={2}>{t.flightRight}</option>
            <option value={1}>{t.flightTop}</option>
            <option value={4}>{t.flightBottom}</option>
            <option value={9}>{t.flightTopLeft}</option>
            <option value={3}>{t.flightTopRight}</option>
            <option value={12}>{t.flightBottomLeft}</option>
            <option value={6}>{t.flightBottomRight}</option>
          </select>
        </label>
      ) : (
        params.map((value, index) => (
          <label key={index}>
            {kind === "scale"
              ? index === 0
                ? t.animationScaleX
                : t.animationScaleY
              : kind === "rotate"
                ? t.animationAngle
                : index === 0
                  ? t.animationMoveX
                  : t.animationMoveY}
            <input
              type="number"
              required
              step={1}
              min={kind === "scale" ? 1 : kind === "rotate" ? -3600 : -14400}
              max={kind === "scale" ? 1000 : kind === "rotate" ? 3600 : 14400}
              value={Number.isFinite(value) ? value : ""}
              onChange={(event) =>
                setParams(
                  params.map((item, i) =>
                    i === index ? event.currentTarget.valueAsNumber : item,
                  ),
                )
              }
            />
          </label>
        ))
      )}
      <label>
        {t.animationTrigger}
        <select
          aria-label={t.animationTrigger}
          value={trigger}
          onChange={(event) => {
            const value = event.currentTarget.value;
            if (value === "click" || value === "with" || value === "after")
              setTrigger(value);
          }}
        >
          <option value="click">{t.animationClick}</option>
          <option value="with">{t.animationWith}</option>
          <option value="after">{t.animationAfter}</option>
        </select>
      </label>
      <label>
        {t.animationDelay}
        <input
          type="number"
          required
          min={0}
          max={60000}
          step={1}
          value={Number.isFinite(delay) ? delay : ""}
          onChange={(event) => setDelay(event.currentTarget.valueAsNumber)}
        />
      </label>
      <label>
        {t.animationDuration}
        <input
          type="number"
          required
          min={timed ? 100 : 1}
          max={60000}
          step={1}
          value={!timed ? 1 : Number.isFinite(duration) ? duration : ""}
          disabled={!timed}
          onChange={(event) => setDuration(event.currentTarget.valueAsNumber)}
        />
      </label>
      <label>
        {t.animationRepeat}
        <input
          type="number"
          required
          min={1}
          max={100}
          step={1}
          value={!timed ? 1 : Number.isFinite(repeat) ? repeat : ""}
          disabled={!timed}
          onChange={(event) => setRepeat(event.currentTarget.valueAsNumber)}
        />
      </label>
      <button
        type="submit"
        disabled={
          !object ||
          (media && (!playback?.poster || !!playback.reason)) ||
          (editing === undefined &&
            current.items.length >= pptxSlideAnimationCount)
        }
      >
        {editing === undefined ? t.animationAdd : t.animationApply}
      </button>
      {editing !== undefined && (
        <button type="button" onClick={cancel}>
          <Icon name="close" />
          {t.animationCancel}
        </button>
      )}
    </form>
  );
}
