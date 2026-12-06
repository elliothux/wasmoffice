import { ParagraphField } from "./pptx-paragraph-field.js";
import { pptxReason } from "../web/presentation-messages.js";
import type {
  PptxMasterParagraphFormat,
  PptxMasterParagraphStyle,
} from "../web/pptx.js";
import type { UiSnapshot } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { PptxTabs, PptxListFields } from "./pptx-format.js";
import { TextField } from "./pptx-text-field.js";
import { Icon } from "@open-document/ui/icons";

export function PptxMasterParagraph({
  state,
  paragraph,
  disabled,
  apply,
}: {
  state: UiSnapshot;
  paragraph: PptxMasterParagraphStyle;
  disabled: boolean;
  apply: (format: PptxMasterParagraphFormat | null) => void | Promise<void>;
}) {
  const t = messages(state.locale),
    blocked = disabled || !!paragraph.reason;
  return (
    <fieldset disabled={!!paragraph.reason}>
      <legend>
        <Icon name="paragraph-spacing" />
        {t.pptxMasterParagraph}
      </legend>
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
          disabled={blocked}
          aria-pressed={paragraph.alignment === alignment}
          onClick={() => apply({ alignment })}
        >
          {label}
        </button>
      ))}
      <label>
        <input
          type="checkbox"
          checked={paragraph.rtl === true}
          aria-disabled={blocked || undefined}
          onChange={(event) => {
            if (!blocked) apply({ rtl: event.currentTarget.checked });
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
      ).map(([property, label]) => (
        <ParagraphField
          key={property}
          property={property}
          label={label}
          value={paragraph[property]}
          state={state}
          disabled={blocked}
          onApply={apply}
        />
      ))}
      <PptxTabs
        key={JSON.stringify(paragraph.tabs)}
        state={state}
        tabs={paragraph.tabs}
        defaultTab={paragraph.defaultTab}
        disabled={blocked}
        apply={apply}
      />
      <PptxListFields
        key={JSON.stringify(paragraph.list)}
        state={state}
        disabled={blocked}
        list={paragraph.list}
        onApply={apply}
      />
      {(
        [
          ["font", "listFont", t.listFont],
          ["color", "listColor", t.listColor],
        ] as const
      ).map(([property, field, label]) => (
        <TextField
          key={`${field}:${paragraph[field]}`}
          property={property}
          label={label}
          value={paragraph[field]}
          mixed={t.mixed}
          apply={t.apply}
          disabled={blocked}
          onApply={(format) => {
            const value = format[property];
            if (typeof value === "string") apply({ [field]: value });
          }}
        />
      ))}
      <ParagraphField
        property="listSize"
        label={t.listSize}
        value={paragraph.listSize}
        state={state}
        disabled={blocked}
        onApply={apply}
      />
      <button
        type="button"
        disabled={blocked}
        onClick={() =>
          apply({ listFont: null, listColor: null, listSize: null })
        }
      >
        <Icon name="format-painter" />
        {t.listTextStyle}
      </button>
      <button type="button" disabled={blocked} onClick={() => apply(null)}>
        <Icon name="undo" />
        {t.pptxResetMasterParagraph}
      </button>
      {paragraph.reason && <p>{pptxReason(state.locale, paragraph.reason)}</p>}
    </fieldset>
  );
}
