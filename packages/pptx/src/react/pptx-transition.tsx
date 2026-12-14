import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { CommitNumberInput } from "@wasmoffice/ui/commit-number-input";
import { pptxReason } from "../web/presentation-messages.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxSlideEdit } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

export function PptxTransitionForm({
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
  const chinese = state.locale === "zh-CN";
  const { slide, transition: current } = editor.query;
  const [settings, setSettings] = useTargetDraftState(
    editor.query.slide,
    current,
  );
  const effect = settings.value;
  const advance = settings.advance;
  const kind = effect?.kind ?? "";
  const duration = effect?.duration || 1000;
  const direction = effect?.direction ?? "left";
  const after = advance.after ?? 1000;
  const apply = (
    change: Extract<PptxSlideEdit, { action: "transition" | "advance" }>,
  ) => {
    if (disabled || current.reason || editor.query.slide !== slide) return;
    setSettings((settings) =>
      change.action === "transition"
        ? { ...settings, value: change.value }
        : { ...settings, advance: change.value },
    );
    controller.run(async () => {
      try {
        await editor.editSlides(change, slide);
      } catch (error) {
        setSettings(editor.query.transition);
        throw error;
      }
    });
  };

  return (
    <div>
      <fieldset disabled={disabled || !!current.reason}>
        <legend>
          <Icon name="sparkles" />
          {t.transition}
        </legend>
        <label>
          {t.transition}
          <select
            aria-label={t.transition}
            value={kind}
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (
                value !== "none" &&
                value !== "fade" &&
                value !== "push" &&
                value !== "morph" &&
                value !== "morphWords" &&
                value !== "morphCharacters"
              )
                return;
              apply({
                action: "transition",
                value: {
                  kind: value,
                  duration: value === "none" ? 0 : effect?.duration || 1000,
                  direction:
                    value === "push" ? (effect?.direction ?? "left") : "left",
                },
              });
            }}
          >
            <option value="" disabled>
              —
            </option>
            <option value="none">{t.transitionNone}</option>
            <option value="fade">{t.transitionFade}</option>
            <option value="push">{t.transitionPush}</option>
            <option value="morph">
              {chinese
                ? "\u5E73\u6ED1\uFF08\u5BF9\u8C61\uFF09"
                : "Morph (objects)"}
            </option>
            <option value="morphWords">
              {chinese
                ? "\u5E73\u6ED1\uFF08\u5355\u8BCD\uFF09"
                : "Morph (words)"}
            </option>
            <option value="morphCharacters">
              {chinese
                ? "\u5E73\u6ED1\uFF08\u5B57\u7B26\uFF09"
                : "Morph (characters)"}
            </option>
          </select>
        </label>
        <label>
          {t.transitionDuration}
          <CommitNumberInput
            key={duration}
            value={duration}
            min={100}
            max={60000}
            disabled={!kind || kind === "none"}
            apply={(value) => {
              if (effect && effect.kind !== "none")
                apply({
                  action: "transition",
                  value: { ...effect, duration: value },
                });
            }}
          />
        </label>
        <label>
          {t.transitionDirection}
          <select
            aria-label={t.transitionDirection}
            value={direction}
            disabled={kind !== "push"}
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (
                effect?.kind === "push" &&
                (value === "left" ||
                  value === "right" ||
                  value === "up" ||
                  value === "down")
              )
                apply({
                  action: "transition",
                  value: { ...effect, direction: value },
                });
            }}
          >
            <option value="left">{t.alignLeft}</option>
            <option value="right">{t.alignRight}</option>
            <option value="up">{t.alignTop}</option>
            <option value="down">{t.alignBottom}</option>
          </select>
        </label>
        <button
          type="button"
          onClick={() => apply({ action: "transition", value: null })}
        >
          <Icon name="eraser" />
          {t.transitionClear}
        </button>
        <label>
          <input
            type="checkbox"
            checked={advance.click}
            onChange={(event) =>
              apply({
                action: "advance",
                value: {
                  ...advance,
                  click: event.currentTarget.checked,
                },
              })
            }
          />
          {t.advanceClick}
        </label>
        <label>
          <input
            type="checkbox"
            checked={advance.after !== null}
            onChange={(event) =>
              apply({
                action: "advance",
                value: {
                  ...advance,
                  after: event.currentTarget.checked ? 1000 : null,
                },
              })
            }
          />
          {t.advanceAuto}
        </label>
        <label>
          {t.advanceAfter}
          <CommitNumberInput
            key={after}
            value={after}
            min={0}
            max={3600000}
            disabled={advance.after === null}
            apply={(value) =>
              apply({
                action: "advance",
                value: { ...advance, after: value },
              })
            }
          />
        </label>
      </fieldset>
      {current.reason && <p>{pptxReason(state.locale, current.reason)}</p>}
    </div>
  );
}
