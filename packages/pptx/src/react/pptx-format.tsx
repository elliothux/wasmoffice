import { useTargetDraftState } from "@wasmoffice/ui/target-draft";
import { ParagraphField } from "./pptx-paragraph-field.js";
import { TextField } from "./pptx-text-field.js";
import { PptxTextAppearanceFields } from "./pptx-text-appearance.js";
import { pptxReason } from "../web/presentation-messages.js";
import { EditorCommandButton } from "@wasmoffice/ui";
import { pptxParagraphTabCount } from "@wasmoffice/wasm/engine-source";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type {
  PptxTextFormat,
  PptxParagraphFormat,
  PptxListFormat,
  PptxParagraphTab,
} from "../web/pptx.js";
import {
  panelEditingUnavailable,
  type EditorController,
  type UiSnapshot,
} from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";

export const pptxTextToggles = [
  "bold",
  "italic",
  "underline",
  "strike",
] as const;

export function PptxParagraph({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    paragraph = editor.getSnapshot().data.paragraph;
  const target = controller.commands.captureTarget();
  const pendingCommands = editor.pendingDocumentCommands;
  const apply = (format: PptxParagraphFormat) => {
    const target = controller.commands.captureTarget();
    if (target)
      return controller.run(() =>
        editor.editObjects({ action: "textParagraph", format }, () =>
          controller.commands.assertTarget(target),
        ),
      );
  };
  return (
    <fieldset
      key={target?.selection}
      disabled={!target || !!paragraph.reason || panelEditingUnavailable(state)}
    >
      <legend>
        <Icon name="paragraph-spacing" />
        {t.paragraph}
      </legend>
      <label>
        <input
          type="checkbox"
          checked={paragraph.rtl === true}
          ref={(input) => {
            if (input) input.indeterminate = paragraph.rtl === null;
          }}
          aria-disabled={disabled || undefined}
          onChange={(event) => {
            const rtl = event.currentTarget.checked;
            if (!disabled) apply({ rtl });
          }}
        />
        {t.paragraphRtl}
      </label>
      {(
        [
          ["left", t.indentLeft],
          ["right", t.indentRight],
          ["first", t.firstIndent],
          ["before", t.paragraphBefore],
          ["after", t.paragraphAfter],
          ["line", t.lineSpacing],
        ] as const
      ).map(([key, label]) => (
        <ParagraphField
          key={key}
          property={key}
          label={label}
          value={paragraph[key]}
          state={state}
          disabled={disabled}
          onApply={apply}
        />
      ))}
      <PptxTabs
        state={state}
        tabs={paragraph.tabs}
        defaultTab={paragraph.defaultTab}
        disabled={disabled}
        apply={apply}
      />
      <PptxListFields
        state={state}
        disabled={disabled}
        list={paragraph.list}
        level={paragraph.level}
        onApply={apply}
      />
      {(
        [
          ["font", "listFont", t.listFont],
          ["color", "listColor", t.listColor],
        ] as const
      ).map(([property, field, label]) => (
        <TextField
          key={field}
          targetIdentity={target?.selection ?? ""}
          property={property}
          label={label}
          value={paragraph[field]}
          mixed={t.mixed}
          apply={t.apply}
          disabled={disabled}
          busy={pendingCommands > 0}
          onApply={(format) => apply({ [field]: format[property] })}
        />
      ))}
      <ParagraphField
        property="listSize"
        label={t.listSize}
        value={paragraph.listSize}
        state={state}
        disabled={disabled}
        onApply={apply}
      />
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() =>
            editor.editObjects({
              action: "textParagraph",
              format: { listFont: null, listSize: null, listColor: null },
            }),
          )
        }
      >
        <Icon name="format-painter" />
        {t.listTextStyle}
      </button>
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() =>
            editor.editObjects({ action: "clearParagraphFormat" }),
          )
        }
      >
        <Icon name="eraser" />
        {t.clearParagraph}
      </button>
      {paragraph.reason && <p>{pptxReason(state.locale, paragraph.reason)}</p>}
    </fieldset>
  );
}

export function PptxTabs({
  state,
  tabs,
  defaultTab,
  disabled,
  apply,
}: {
  state: UiSnapshot;
  tabs: PptxParagraphTab[] | null;
  defaultTab: number | null;
  disabled: boolean;
  apply: (format: PptxParagraphFormat) => void;
}) {
  const t = messages(state.locale);
  const [draft, setDraft] = useTargetDraftState<PptxParagraphTab[]>(
    "",
    tabs ?? [],
  );
  const update = (index: number, change: Partial<PptxParagraphTab>) =>
    setDraft(
      draft.map((tab, i) => (i === index ? { ...tab, ...change } : tab)),
    );
  return (
    <>
      <ParagraphField
        property="defaultTab"
        label={t.defaultTabInterval}
        value={defaultTab}
        state={state}
        disabled={disabled}
        onApply={apply}
      />
      <button
        type="button"
        aria-disabled={disabled || undefined}
        onClick={() => {
          if (!disabled) apply({ defaultTab: null });
        }}
      >
        <Icon name="undo" />
        {t.restoreDefaultTab}
      </button>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          apply({ tabs: [...draft].sort((a, b) => a.position - b.position) });
        }}
      >
        <fieldset
          disabled={disabled || !!state.file?.editor.pendingDocumentCommands}
        >
          <legend>
            <Icon name="key-tab" />
            {t.tabStops}
          </legend>
          {tabs === null && <p>{t.mixed}</p>}
          {draft.map((tab, index) => (
            <div key={index}>
              <label>
                {t.tabPosition}
                <input
                  aria-label={`${t.tabPosition} ${index + 1}`}
                  type="number"
                  required
                  min={0}
                  max={1584}
                  step={0.05}
                  value={Number.isFinite(tab.position) ? tab.position : ""}
                  onChange={(event) =>
                    update(index, {
                      position: event.currentTarget.valueAsNumber,
                    })
                  }
                />
              </label>
              <label>
                {t.tabAlignment}
                <select
                  aria-label={`${t.tabAlignment} ${index + 1}`}
                  value={tab.align}
                  onChange={(event) => {
                    const align = (
                      ["left", "center", "right", "decimal"] as const
                    ).find((value) => value === event.currentTarget.value);
                    if (align) update(index, { align });
                  }}
                >
                  <option value="left">{t.alignLeft}</option>
                  <option value="center">{t.alignCenter}</option>
                  <option value="right">{t.alignRight}</option>
                  <option value="decimal">{t.tabDecimal}</option>
                </select>
              </label>
              <button
                type="button"
                aria-label={`${t.removeTabStop} ${index + 1}`}
                onClick={() => setDraft(draft.filter((_, i) => i !== index))}
              >
                <Icon name="trash" />
                {t.removeTabStop}
              </button>
            </div>
          ))}
          <button
            type="button"
            disabled={
              draft.length >= pptxParagraphTabCount ||
              draft.some(
                (tab) => !Number.isFinite(tab.position) || tab.position >= 1584,
              )
            }
            onClick={() =>
              setDraft([
                ...draft,
                {
                  position: Math.min(
                    1584,
                    Math.max(0, ...draft.map((tab) => tab.position)) + 36,
                  ),
                  align: "left",
                },
              ])
            }
          >
            <Icon name="plus" />
            {t.addTabStop}
          </button>
          <button type="submit">
            <Icon name="check" />
            {t.applyTabStops}
          </button>
          <button type="button" onClick={() => apply({ tabs: [] })}>
            <Icon name="eraser" />
            {t.clearTabStops}
          </button>
          <button type="button" onClick={() => apply({ tabs: null })}>
            <Icon name="undo" />
            {t.restoreTabStops}
          </button>
        </fieldset>
      </form>
    </>
  );
}

export function PptxListFields({
  state,
  disabled,
  list,
  level,
  onApply,
}: {
  state: UiSnapshot;
  disabled: boolean;
  list: PptxListFormat | null;
  level?: number | null;
  onApply: (format: PptxParagraphFormat) => void;
}) {
  const t = messages(state.locale);
  const [kind, setKind] = useTargetDraftState("", list?.kind ?? "bullet");
  const [symbol, setSymbol] = useTargetDraftState(
    "",
    list?.kind === "bullet" ? list.value : "•",
  );
  const [number, setNumber] = useTargetDraftState<
    Extract<PptxListFormat, { kind: "number" }>["value"]
  >("", list?.kind === "number" ? list.value : "arabicPeriod");
  const [start, setStart] = useTargetDraftState(
    "",
    list?.kind === "number" ? list.start : 1,
  );
  const [draftLevel, setLevel] = useTargetDraftState(
    "",
    level == null ? "" : String(level + 1),
  );
  const numberStyles = [
    ["arabicPeriod", t.listFormat_decimal],
    ["arabicParenBoth", "(1) (2) (3)"],
    ["arabicParenR", "1) 2) 3)"],
    ["arabicPlain", "1 2 3"],
    ["arabicDbPeriod", "１. ２. ３."],
    ["arabicDbPlain", "１ ２ ３"],
    ["circleNumDbPlain", "① ② ③"],
    ["alphaLcPeriod", t.listFormat_lowerLetter],
    ["alphaLcParenBoth", "(a) (b) (c)"],
    ["alphaLcParenR", "a) b) c)"],
    ["alphaUcPeriod", t.listFormat_upperLetter],
    ["alphaUcParenBoth", "(A) (B) (C)"],
    ["alphaUcParenR", "A) B) C)"],
    ["romanLcPeriod", t.listFormat_lowerRoman],
    ["romanLcParenBoth", "(i) (ii) (iii)"],
    ["romanLcParenR", "i) ii) iii)"],
    ["romanUcPeriod", t.listFormat_upperRoman],
    ["romanUcParenBoth", "(I) (II) (III)"],
    ["romanUcParenR", "I) II) III)"],
  ] as const;
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        if (kind === "picture") return;
        onApply({
          list:
            kind === "number"
              ? { kind, value: number, start }
              : kind === "bullet"
                ? { kind, value: symbol }
                : { kind: "none" },
        });
      }}
    >
      <label>
        {t.listFormat}
        <select
          aria-label={t.listFormat}
          value={kind}
          onChange={(event) => {
            const kind = event.currentTarget.value;
            if (kind === "none" || kind === "bullet" || kind === "number")
              setKind(kind);
          }}
        >
          <option value="none">{t.removeList}</option>
          <option value="bullet">{t.listFormat_bullet}</option>
          <option value="number">{t.listFormat_decimal}</option>
          {kind === "picture" && (
            <option value="picture" disabled>
              {t.pictureBullet}
            </option>
          )}
        </select>
      </label>
      {kind === "bullet" && (
        <label>
          {t.listSymbol}
          <input
            aria-label={t.listSymbol}
            required
            maxLength={16}
            value={symbol}
            onChange={(event) => setSymbol(event.currentTarget.value)}
          />
        </label>
      )}
      {kind === "number" && (
        <>
          <label>
            {t.numberingFormat}
            <select
              aria-label={t.numberingFormat}
              value={number}
              onChange={(event) => {
                const value = numberStyles.find(
                  ([key]) => key === event.currentTarget.value,
                )?.[0];
                if (value) setNumber(value);
              }}
            >
              {numberStyles.map(([value, label]) => (
                <option key={value} value={value}>
                  {label}
                </option>
              ))}
            </select>
          </label>
          <label>
            {t.listStart}
            <input
              aria-label={t.listStart}
              type="number"
              min={1}
              max={32767}
              required
              value={start}
              onChange={(event) => setStart(Number(event.currentTarget.value))}
            />
          </label>
        </>
      )}
      <button type="submit" disabled={disabled || kind === "picture"}>
        <Icon name="check" />
        {t.applyList}
      </button>
      {level !== undefined && (
        <>
          <label>
            {t.listLevel}
            <input
              aria-label={t.listLevel}
              type="number"
              min={1}
              max={9}
              placeholder={level === null ? t.mixed : ""}
              value={draftLevel}
              onChange={(event) => setLevel(event.currentTarget.value)}
            />
          </label>
          <button
            type="button"
            disabled={disabled || !draftLevel}
            onClick={() => onApply({ level: Number(draftLevel) - 1 })}
          >
            <Icon name="refresh" />
            {t.updateListLevel}
          </button>
        </>
      )}
    </form>
  );
}

export function PptxFormat({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
}) {
  const t = messages(state.locale),
    format = editor.getSnapshot().data.formatting;
  const target = controller.commands.captureTarget();
  const apply = (format: PptxTextFormat) => {
    const target = controller.commands.captureTarget();
    if (target)
      controller.run(() =>
        editor.editObjects({ action: "textFormat", format }, () =>
          controller.commands.assertTarget(target),
        ),
      );
  };
  return (
    <fieldset disabled={!!format.reason || panelEditingUnavailable(state)}>
      <legend>
        <Icon name="format-painter" />
        {t.textFormat}
      </legend>
      {(
        [
          ["font", t.fontFamily],
          ["size", t.fontSize],
          ["spacing", t.characterSpacing],
          ["color", t.textColor],
          ["highlight", t.highlightColor],
        ] as const
      ).map(([key, label]) => (
        <TextField
          key={key}
          targetIdentity={editor
            .getSnapshot()
            .data.selection.objects.join("\0")}
          property={key}
          label={label}
          value={format[key]}
          mixed={t.mixed}
          apply={t.apply}
          disabled={!target}
          busy={editor.pendingDocumentCommands > 0}
          revision={target?.revision}
          onApply={apply}
        />
      ))}
      <div className="flex flex-wrap gap-1">
        {pptxTextToggles.map((id) => (
          <EditorCommandButton key={id} id={id} iconOnly />
        ))}
      </div>
      <PptxTextAppearanceFields
        key={target?.selection}
        state={state}
        pictures={format.pictures ?? []}
        disabled={!target || disabled}
        apply={(appearance) => apply({ appearance })}
      />
      {(
        [
          ["left", t.alignLeft],
          ["center", t.alignCenter],
          ["right", t.alignRight],
          ["justify", t.alignJustify],
        ] as const
      ).map(([alignment, label]) => (
        <button
          key={alignment}
          type="button"
          disabled={disabled}
          aria-pressed={format.alignment === alignment}
          onClick={() =>
            controller.run(() =>
              editor.editObjects({ action: "textAlign", alignment }),
            )
          }
        >
          {label}
        </button>
      ))}
      {(["superscript", "subscript"] as const).map((script) => (
        <button
          key={script}
          type="button"
          disabled={disabled}
          aria-pressed={
            format.script === null ? "mixed" : format.script === script
          }
          onClick={() =>
            apply({ script: format.script === script ? "baseline" : script })
          }
        >
          {t[script]}
        </button>
      ))}
      <button
        type="button"
        disabled={disabled || format.highlight === ""}
        onClick={() => apply({ highlight: "" })}
      >
        <Icon name="eraser" />
        {t.highlight_none}
      </button>
      {format.reason && <p>{pptxReason(state.locale, format.reason)}</p>}
      <button
        type="button"
        disabled={disabled}
        onClick={() =>
          controller.run(() =>
            editor.editObjects({ action: "clearTextFormat" }),
          )
        }
      >
        <Icon name="eraser" />
        {t.clearFont}
      </button>
    </fieldset>
  );
}
