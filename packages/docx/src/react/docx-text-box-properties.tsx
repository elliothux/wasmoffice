import { useTargetDraftState } from "@open-document/ui/target-draft";
import type { DocxTextBoxProperties as Properties } from "../web/foundation.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { docxTextBoxInsetPoints } from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";

export function DocxTextBoxProperties({
  controller,
  state,
  value,
  reason,
  disabled,
  apply,
}: {
  controller: EditorController;
  state: UiSnapshot;
  value: Properties;
  reason: string;
  disabled: boolean;
  apply: (properties: Properties) => Promise<void>;
}) {
  const t = messages(state.locale);
  const [draft, setDraft] = useTargetDraftState("", value);
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() => apply(draft));
      }}
    >
      <fieldset disabled={disabled || !!reason}>
        <legend>
          <Icon name="text-box" />
          {t.docxTextBoxLayout}
        </legend>
        {[
          t.docxTextBoxTop,
          t.docxTextBoxRight,
          t.docxTextBoxBottom,
          t.docxTextBoxLeft,
        ].map((label, index) => (
          <label key={label}>
            {label}
            <input
              type="number"
              required
              step="any"
              min={0}
              max={docxTextBoxInsetPoints}
              value={
                Number.isFinite(draft.insets[index]) ? draft.insets[index] : ""
              }
              onChange={(event) => {
                const insets: Properties["insets"] = [...draft.insets];
                insets[index] = event.currentTarget.valueAsNumber;
                setDraft({ ...draft, insets });
              }}
            />
          </label>
        ))}
        <label>
          {t.docxTextBoxAnchor}
          <select
            aria-label={t.docxTextBoxAnchor}
            value={draft.anchor}
            onChange={(event) => {
              const anchor = event.currentTarget.value;
              if (anchor === "t" || anchor === "ctr" || anchor === "b")
                setDraft({ ...draft, anchor });
            }}
          >
            <option value="t">{t.alignTop}</option>
            <option value="ctr">{t.alignMiddle}</option>
            <option value="b">{t.alignBottom}</option>
          </select>
        </label>
        <label>
          <input
            type="checkbox"
            checked={draft.wrap}
            onChange={(event) =>
              setDraft({ ...draft, wrap: event.currentTarget.checked })
            }
          />
          {t.docxTextBoxWrap}
        </label>
        <label>
          <input
            type="checkbox"
            checked={draft.clip}
            onChange={(event) =>
              setDraft({ ...draft, clip: event.currentTarget.checked })
            }
          />
          {t.docxTextBoxClip}
        </label>
        <button type="submit">
          <Icon name="check" />
          {t.applyDocxTextBoxLayout}
        </button>
      </fieldset>
      {reason && <p>{reason}</p>}
    </form>
  );
}
