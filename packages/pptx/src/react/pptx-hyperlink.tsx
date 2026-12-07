import { useTargetDraftState } from "@open-document/ui/target-draft";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";
import type { PptxHyperlink } from "../web/pptx.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import { pptxReason } from "../web/presentation-messages.js";
import type { EditorController, UiSnapshot } from "./context.js";

export function PptxHyperlinkForm({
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
    query = editor.getSnapshot().data;
  const textMode = query.selection.mode === "text";
  const current = textMode
    ? query.textHyperlink
    : query.objects.find((object) => object.id === query.selection.object)
        ?.hyperlink;
  const link = current?.value;
  const [kind, setKind] = useTargetDraftState<PptxHyperlink["kind"]>(
    "",
    link?.kind ?? "external",
  );
  const [address, setAddress] = useTargetDraftState(
    "",
    link?.kind === "external" ? link.target : "",
  );
  const [slide, setSlide] = useTargetDraftState(
    "",
    link?.kind === "slide" ? link.target : (query.slides[0]?.id ?? ""),
  );
  const actions = [
    ["firstslide", t.hyperlinkFirstSlide],
    ["lastslide", t.hyperlinkLastSlide],
    ["nextslide", t.hyperlinkNextSlide],
    ["previousslide", t.hyperlinkPreviousSlide],
    ["lastslideviewed", t.hyperlinkLastViewed],
    ["endshow", t.hyperlinkEndShow],
  ] as const;
  const [action, setAction] = useTargetDraftState<
    Extract<PptxHyperlink, { kind: "action" }>["target"]
  >("", link?.kind === "action" ? link.target : "nextslide");
  const blocked =
    disabled ||
    query.selection.objects.length !== 1 ||
    !current ||
    !!current.reason;
  return (
    <section aria-label={textMode ? t.textHyperlink : t.objectHyperlink}>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.editObjects({
              action: "hyperlink",
              link:
                kind === "action"
                  ? { kind, target: action }
                  : { kind, target: kind === "external" ? address : slide },
            }),
          );
        }}
      >
        <fieldset disabled={blocked}>
          <legend>
            <Icon name="link" />
            {textMode ? t.textHyperlink : t.objectHyperlink}
          </legend>
          <label>
            {t.hyperlinkKind}
            <select
              aria-label={t.hyperlinkKind}
              value={kind}
              onChange={(event) => {
                const kind = event.currentTarget.value;
                if (
                  kind === "external" ||
                  kind === "slide" ||
                  kind === "action"
                )
                  setKind(kind);
              }}
            >
              <option value="external">{t.hyperlinkExternal}</option>
              <option value="slide">{t.hyperlinkSlide}</option>
              <option value="action">{t.hyperlinkAction}</option>
            </select>
          </label>
          {kind === "external" ? (
            <label>
              {t.hyperlinkAddress}
              <input
                type="url"
                required
                maxLength={2048}
                value={address}
                onChange={(event) => setAddress(event.currentTarget.value)}
              />
            </label>
          ) : kind === "action" ? (
            <label>
              {t.hyperlinkNavigation}
              <select
                aria-label={t.hyperlinkNavigation}
                value={action}
                onChange={(event) => {
                  const choice = actions.find(
                    ([value]) => value === event.currentTarget.value,
                  );
                  if (choice) setAction(choice[0]);
                }}
              >
                {actions.map(([value, label]) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </select>
            </label>
          ) : (
            <label>
              {t.hyperlinkTargetSlide}
              <select
                aria-label={t.hyperlinkTargetSlide}
                value={slide}
                onChange={(event) => setSlide(event.currentTarget.value)}
              >
                {query.slides.map((slide, index) => (
                  <option key={slide.id} value={slide.id}>
                    {index + 1}. {slide.title}
                  </option>
                ))}
              </select>
            </label>
          )}
          <button type="submit">
            <Icon name="check" />
            {t.hyperlinkApply}
          </button>
          <button
            type="button"
            disabled={!link && !(textMode && query.textHyperlink.mixed)}
            onClick={() =>
              controller.run(() =>
                editor.editObjects({ action: "hyperlink", link: null }),
              )
            }
          >
            <Icon name="trash" />
            {t.hyperlinkRemove}
          </button>
        </fieldset>
      </form>
      {current?.reason && <p>{pptxReason(state.locale, current.reason)}</p>}
      {!blocked &&
        link &&
        (link.kind === "external" ? (
          <a href={link.target} target="_blank" rel="noopener noreferrer">
            {t.hyperlinkOpen}
          </a>
        ) : link.kind === "action" &&
          (link.target === "lastslideviewed" || link.target === "endshow") ? (
          <p>{t.hyperlinkShowOnly}</p>
        ) : (
          <button
            type="button"
            onClick={() => controller.run(() => editor.followHyperlink())}
          >
            <Icon name="arrow-right" />
            {t.hyperlinkOpen}
          </button>
        ))}
    </section>
  );
}
