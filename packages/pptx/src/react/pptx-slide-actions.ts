import { pptxSlideCountLimit } from "@open-document/wasm/engine-source";
import { messages } from "@open-document/ui/messages";
import type { RibbonAction } from "@open-document/ui/ribbon";
import type { PptxSlideEdit } from "../web/pptx.js";
import type { PanelProps } from "./context.js";

export function slideActions(
  {
    controller,
    state,
    file,
    disabled,
  }: Pick<PanelProps, "controller" | "state" | "file" | "disabled">,
  slide: number | string,
): readonly RibbonAction[] {
  const t = messages(state.locale);
  const { editor } = file;
  const { slides, slideOrderReason, slideVisibilityReason, revision } =
    editor.getSnapshot().data;
  const rail = typeof slide === "string";
  const index = rail ? slides.findIndex(({ id }) => id === slide) : slide;
  const target = slides[index];
  if (!target) return [];
  const orderBlocked = disabled || !!slideOrderReason;
  const edit = (change: PptxSlideEdit) => () => {
    const { busy, blocking, data } = editor.getSnapshot();
    if (blocking) return;
    if (rail) {
      const live = controller.getUiSnapshot();
      if (
        busy ||
        data.revision !== revision ||
        live.file !== file ||
        live.mode !== "edit" ||
        live.loading ||
        live.document?.recoveryNeeded ||
        live.document?.paused ||
        live.document?.closed ||
        live.document?.composition ||
        live.document?.dragging
      )
        return;
    }
    controller.run(() =>
      editor.editSlides(change, target.id, busy ? undefined : revision),
    );
  };
  return [
    {
      label: t.copySlide,
      icon: "copy",
      disabled: orderBlocked || slides.length >= pptxSlideCountLimit,
      run: edit({ action: "copy" }),
    },
    {
      label: t.deleteSlide,
      icon: "trash",
      disabled: orderBlocked || slides.length <= 1,
      run: edit({ action: "delete" }),
    },
    {
      label: target.hidden ? t.showSlide : t.hideSlide,
      icon: target.hidden ? "eye" : "eye-off",
      disabled: disabled || !!slideVisibilityReason,
      run: edit({ action: "hidden", hidden: !target.hidden }),
    },
    {
      label: t.slideEarlier,
      icon: "chevron-up",
      disabled: orderBlocked || index === 0,
      run: edit({ action: "move", index: index - 1 }),
    },
    {
      label: t.slideLater,
      icon: "chevron-down",
      disabled: orderBlocked || index === slides.length - 1,
      run: edit({ action: "move", index: index + 1 }),
    },
  ];
}
