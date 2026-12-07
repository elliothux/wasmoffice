import { CatalogButton, useCatalogLocked } from "@wasmoffice/ui/catalog-button";
import { useEditorSlice } from "@wasmoffice/ui/use-editor-slice";
import { pptxReason } from "../web/presentation-messages.js";
import type { PptxQuery } from "../core/pptx.js";
import {
  memo,
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
} from "react";
import {
  createRibbonMenuHandle,
  RibbonContextMenuPopup,
  RibbonContextMenuRoot,
  RibbonContextMenuTrigger,
  RibbonMenuPopup,
  RibbonMenuRoot,
  RibbonMenuTrigger,
  type RibbonAction,
} from "@wasmoffice/ui/ribbon";
import { pptxSlideCountLimit } from "@wasmoffice/wasm/engine-source";
import type { PanelProps } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import { CachedThumbnail, useThumbnails } from "@wasmoffice/ui/thumbnails";
import { slideActions } from "./pptx-slide-actions.js";
import { PptxSlideRail } from "./pptx-slide-rail.js";
import { presentationThumbnailVersion } from "../web/presentation-semantics.js";

export function PptxSlideList(props: PanelProps) {
  const {
    file: { editor },
    controller,
    state,
  } = props;
  const query = editor.getSnapshot().data;
  const loadThumbnail = useCallback(
    (slide: string, revision: number, signal: AbortSignal) =>
      editor.preview({ slide, revision, signal }),
    [editor],
  );
  const readThumbnails = useCallback(() => {
    const snapshot = editor.getSnapshot();
    const { slides, slide, revision } = snapshot.data;
    return {
      keys: slides.map(({ id }) => id),
      active: slide,
      revision,
      paused:
        controller.store.get("interactionLock").disabled ||
        editor.pointerPressed ||
        !!snapshot.busy ||
        snapshot.recoveryNeeded,
      version: (id: string) =>
        presentationThumbnailVersion(editor, id, revision),
    };
  }, [controller, editor]);
  const thumbnails = useThumbnails(
    loadThumbnail,
    controller.subscribe,
    readThumbnails,
  );
  return (
    <PptxSlideRail locale={state.locale}>
      <SlideNavigation props={props} query={query} thumbnails={thumbnails} />
    </PptxSlideRail>
  );
}

interface NavigationProps {
  props: PanelProps;
  query: PptxQuery;
  thumbnails: ReturnType<typeof useThumbnails>;
}

const SlideNavigation = memo(SlideNavigationView, sameNavigation);

function SlideNavigationView({ props, thumbnails, query }: NavigationProps) {
  const { file, controller, state, disabled, workspace } = props;
  const { editor } = file;
  const t = messages(state.locale),
    sections = query.sections.items,
    prefix = useId();
  const [collapsed, setCollapsed] = useState<Set<string>>(() => new Set());
  const drag = useRef<{ slide: string; revision: number } | null>(null);
  const [drop, setDrop] = useState<string>();
  const canEdit = state.mode === "edit" && !state.document?.recoveryNeeded;
  const [menuHandle] = useState(() => createRibbonMenuHandle());
  const [menu, setMenu] = useState<{
    file: PanelProps["file"];
    trigger: Element;
    actions: ReturnType<typeof slideActions>;
  }>();
  const [contextSlide, setContextSlide] = useState<string>();
  const contextSlideRef = useRef<string | undefined>(undefined);
  useLayoutEffect(() => {
    if (!menu) return;
    const stale =
      !canEdit ||
      !workspace ||
      menu.file !== file ||
      !menu.trigger.isConnected ||
      Boolean(menu.trigger.closest("[hidden]"));
    if (!stale) return;
    if (canEdit && workspace) menuHandle.close();
    setMenu(undefined);
  }, [canEdit, file, menu, menuHandle, workspace]);
  const canMove = canEdit && !disabled && !query.slideOrderReason;
  const locked = () => controller.store.get("interactionLock").disabled;
  const active = sections.find((s) => s.slides.includes(query.slide))?.id;
  useEffect(() => {
    drag.current = null;
    setDrop(undefined);
    setCollapsed(new Set());
  }, [editor]);
  useEffect(() => {
    setCollapsed((previous) => {
      const next = new Set(
        [...previous].filter((id) => sections.some((s) => s.id === id)),
      );
      return next.size === previous.size ? previous : next;
    });
  }, [sections]);
  useEffect(() => {
    if (!active) return;
    setCollapsed((previous) => {
      if (!previous.has(active)) return previous;
      const next = new Set(previous);
      next.delete(active);
      return next;
    });
  }, [query.slide, active]);
  const indices = new Map(query.slides.map(({ id }, index) => [id, index]));
  const owned = new Set(sections.flatMap((s) => s.slides));
  const page = (id: string) => {
    const index = indices.get(id)!,
      slide = query.slides[index]!;
    const caption = { props, id, index, hidden: slide.hidden };
    return (
      <div
        className="wasmoffice-slide-entry"
        key={id}
        data-slide-id={id}
        data-drop={drop === id || undefined}
        onDragOver={(event) => {
          if (
            locked() ||
            !canMove ||
            !drag.current ||
            drag.current.slide === id
          )
            return;
          event.preventDefault();
          event.dataTransfer.dropEffect = "move";
          setDrop(id);
        }}
        onDragLeave={(event) => {
          if (
            !(event.relatedTarget instanceof Node) ||
            !event.currentTarget.contains(event.relatedTarget)
          )
            setDrop(undefined);
        }}
        onDrop={(event) => {
          const source = drag.current;
          if (locked() || !canMove || !source || source.slide === id) return;
          event.preventDefault();
          drag.current = null;
          setDrop(undefined);
          controller.run(() =>
            editor.editSlides(
              { action: "move", index },
              source.slide,
              source.revision,
            ),
          );
        }}
      >
        <CatalogButton
          controller={controller}
          type="button"
          className="wasmoffice-slide-select"
          navigation
          disabled={disabled}
          draggable={canMove && query.slides.length > 1}
          aria-keyshortcuts={canMove ? "Alt+ArrowUp Alt+ArrowDown" : undefined}
          aria-current={query.slide === id ? "page" : undefined}
          onClick={() => controller.run(() => editor.showSlide(id))}
          onDragStart={(event) => {
            if (!canMove || locked() || editor.getSnapshot().busy) {
              event.preventDefault();
              return;
            }
            drag.current = {
              slide: id,
              revision: editor.getSnapshot().revision,
            };
            event.dataTransfer.effectAllowed = "move";
            event.dataTransfer.setData(
              "application/x-wasmoffice-slide",
              "move",
            );
          }}
          onDragEnd={() => {
            drag.current = null;
            setDrop(undefined);
          }}
          onKeyDown={(event) => {
            if (
              !canMove ||
              locked() ||
              !event.altKey ||
              (event.key !== "ArrowUp" && event.key !== "ArrowDown")
            )
              return;
            const target = index + (event.key === "ArrowUp" ? -1 : 1);
            if (target < 0 || target >= query.slides.length) return;
            const { busy, blocking, revision } = editor.getSnapshot();
            if (blocking) return;
            event.preventDefault();
            controller.run(() =>
              editor.editSlides(
                { action: "move", index: target },
                id,
                busy ? undefined : revision,
              ),
            );
          }}
        >
          <CachedThumbnail
            cache={thumbnails}
            id={id}
            className="wasmoffice-slide-preview"
            aspectRatio={query.width / query.height}
          />
          <SlideCaption {...caption} />
        </CatalogButton>
        {canEdit && workspace && (
          <SlideMenuTrigger {...caption} handle={menuHandle} />
        )}
      </div>
    );
  };
  const contextActions: readonly RibbonAction[] =
    canEdit && workspace && contextSlide && !disabled
      ? [
          {
            label: t.addSlide,
            icon: "file-plus",
            disabled:
              query.slides.length >= pptxSlideCountLimit ||
              !!query.slideOrderReason,
            run: () =>
              controller.run(() =>
                editor.editSlides({ action: "add" }, contextSlide),
              ),
          },
          ...slideActions(props, contextSlide),
        ]
      : [];
  const nav = (
    <nav
      className="wasmoffice-sidebar wasmoffice-slide-list"
      aria-label={t.slide}
    >
      {canEdit && workspace && (
        <RibbonMenuRoot
          handle={menuHandle}
          modal={false}
          onOpenChange={(open, details) => {
            if (!open) {
              setMenu(undefined);
              return;
            }
            const trigger = details.trigger;
            const id = trigger?.getAttribute("data-slide-id");
            const actions = id && !locked() ? slideActions(props, id) : [];
            if (!trigger || !actions.length) {
              details.cancel();
              return;
            }
            setMenu({ file, trigger, actions });
          }}
        >
          {menu?.file === file && (
            <SlideMenuPopup
              controller={controller}
              actions={menu.actions}
              portal={workspace.portal}
              disabled={disabled}
            />
          )}
        </RibbonMenuRoot>
      )}
      {sections.length > 0 && (
        <div className="wasmoffice-section-actions">
          <CatalogButton
            controller={controller}
            type="button"
            disabled={disabled}
            onClick={() => setCollapsed(new Set(sections.map((s) => s.id)))}
          >
            <Icon name="chevron-up" />
            {t.collapseSections}
          </CatalogButton>
          <CatalogButton
            controller={controller}
            type="button"
            disabled={disabled}
            onClick={() => setCollapsed(new Set())}
          >
            <Icon name="chevron-down" />
            {t.expandSections}
          </CatalogButton>
        </div>
      )}
      {query.slides.filter((s) => !owned.has(s.id)).map((s) => page(s.id))}
      {sections.map((section) => {
        const folded = collapsed.has(section.id),
          name = section.name || t.defaultSection,
          id = `${prefix}-${section.id}`;
        return (
          <div key={section.id} role="group" aria-label={name}>
            <CatalogButton
              controller={controller}
              type="button"
              className="wasmoffice-section-heading"
              disabled={disabled}
              aria-expanded={!folded}
              aria-controls={id}
              aria-current={
                folded && active === section.id ? "true" : undefined
              }
              onClick={() =>
                setCollapsed((previous) => {
                  const next = new Set(previous);
                  if (next.has(section.id)) next.delete(section.id);
                  else next.add(section.id);
                  return next;
                })
              }
            >
              <Icon name={folded ? "chevron-right" : "chevron-down"} />
              {name} ({section.slides.length})
            </CatalogButton>
            <div id={id} className="wasmoffice-section-pages" hidden={folded}>
              {section.slides.map(page)}
            </div>
          </div>
        );
      })}
    </nav>
  );
  if (!canEdit || !workspace) return nav;
  return (
    <RibbonContextMenuRoot
      onOpenChange={(open, details) => {
        if (open) {
          if (!contextSlideRef.current || locked()) details.cancel();
          return;
        }
        contextSlideRef.current = undefined;
      }}
    >
      <RibbonContextMenuTrigger
        render={nav}
        onContextMenuCapture={(event) => {
          const entry =
            event.target instanceof Element
              ? event.target.closest<HTMLElement>("[data-slide-id]")
              : null;
          const id = entry?.getAttribute("data-slide-id") ?? undefined;
          if (!id || locked()) {
            contextSlideRef.current = undefined;
            return;
          }
          contextSlideRef.current = id;
          setContextSlide(id);
        }}
      />
      <SlideContextMenuPopup
        controller={controller}
        actions={contextActions}
        label={t.slideActions}
        portal={workspace.portal}
        disabled={disabled}
      />
    </RibbonContextMenuRoot>
  );
}

interface SlideCaptionProps {
  props: PanelProps;
  id: string;
  index: number;
  hidden: boolean;
}

function useSlideCaption({ props, index, id, hidden }: SlideCaptionProps) {
  const { controller, file, state } = props;
  const title = useEditorSlice(controller.store, "document", () => {
    const slide = file.editor.getSnapshot().data.slides[index];
    return slide?.id === id ? slide.title : undefined;
  });
  const t = messages(state.locale);
  return `${index + 1}. ${title || t.slide}${hidden ? ` (${t.hiddenSlide})` : ""}`;
}

function SlideCaption(props: SlideCaptionProps) {
  return <span>{useSlideCaption(props)}</span>;
}

function SlideMenuTrigger(
  props: SlideCaptionProps & {
    handle: ReturnType<typeof createRibbonMenuHandle>;
  },
) {
  const label = useSlideCaption(props);
  const locked = useCatalogLocked(props.props.controller);
  const t = messages(props.props.state.locale);
  return (
    <RibbonMenuTrigger
      handle={props.handle}
      data-slide-id={props.id}
      aria-label={t.slideActions + " · " + label}
      className="wasmoffice-slide-menu"
      disabled={locked || props.props.disabled}
    >
      <Icon name="more-horizontal" />
    </RibbonMenuTrigger>
  );
}

function SlideMenuPopup({
  controller,
  disabled,
  ...props
}: Parameters<typeof RibbonMenuPopup>[0] & Pick<PanelProps, "controller">) {
  const locked = useCatalogLocked(controller);
  return <RibbonMenuPopup {...props} disabled={disabled || locked} />;
}

function SlideContextMenuPopup({
  controller,
  disabled,
  ...props
}: Parameters<typeof RibbonContextMenuPopup>[0] &
  Pick<PanelProps, "controller">) {
  const locked = useCatalogLocked(controller);
  return <RibbonContextMenuPopup {...props} disabled={disabled || locked} />;
}

function sameNavigation(before: NavigationProps, after: NavigationProps) {
  const a = before.query,
    b = after.query;
  const p = before.props,
    q = after.props;
  if (
    before.thumbnails !== after.thumbnails ||
    p.controller !== q.controller ||
    p.file !== q.file ||
    p.disabled !== q.disabled ||
    p.workspace?.portal !== q.workspace?.portal ||
    p.state.locale !== q.state.locale ||
    p.state.mode !== q.state.mode ||
    p.state.document?.recoveryNeeded !== q.state.document?.recoveryNeeded
  )
    return false;
  if (a === b) return true;
  // Pointer previews replace the core query while the slide rail usually stays identical.
  return (
    a.slide === b.slide &&
    a.width === b.width &&
    a.height === b.height &&
    a.slideOrderReason === b.slideOrderReason &&
    a.slideVisibilityReason === b.slideVisibilityReason &&
    a.slides.length === b.slides.length &&
    a.slides.every((slide, i) => {
      const next = b.slides[i]!;
      return slide.id === next.id && slide.hidden === next.hidden;
    }) &&
    a.sections.items.length === b.sections.items.length &&
    a.sections.items.every((section, i) => {
      const next = b.sections.items[i]!;
      return (
        section.id === next.id &&
        section.name === next.name &&
        section.slides.length === next.slides.length &&
        section.slides.every((id, j) => id === next.slides[j])
      );
    })
  );
}

export function PptxViewSelector({
  file,
  controller,
  state,
  disabled,
}: PanelProps) {
  const id = useId();
  const t = messages(state.locale);
  const { editor } = file;
  const { editView, slide } = editor.getSnapshot().data;
  return (
    <section className="wasmoffice-pptx-source-picker">
      <label htmlFor={id}>{t.pptxEditView}</label>
      <select
        id={id}
        value={editView.kind === "slide" ? "" : slide}
        disabled={disabled || !!editView.reason}
        aria-disabled={editor.pendingDocumentCommands > 0 || undefined}
        onChange={(event) => {
          if (editor.pendingDocumentCommands > 0) return;
          const part = event.currentTarget.value || editView.slide;
          controller.run(() => editor.showSlide(part, { focusCanvas: false }));
        }}
      >
        <option value="">{t.pptxSlideView}</option>
        {(["master", "layout"] as const).map((kind) => (
          <optgroup
            key={kind}
            label={kind === "master" ? t.slideMaster : t.slideLayout}
          >
            {editView.choices
              .filter((choice) => choice.kind === kind)
              .map((choice, index) => (
                <option key={choice.id} value={choice.id}>
                  {choice.name ||
                    `${kind === "master" ? t.slideMaster : t.slideLayout} ${index + 1}`}
                </option>
              ))}
          </optgroup>
        ))}
      </select>
      {editView.reason && <p>{pptxReason(state.locale, editView.reason)}</p>}
    </section>
  );
}
