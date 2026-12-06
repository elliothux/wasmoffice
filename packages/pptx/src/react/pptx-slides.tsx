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
} from "@open-document/ui/ribbon";
import { pptxSlideCountLimit } from "@open-document/wasm/engine-source";
import type { PanelProps } from "./context.js";
import { messages } from "@open-document/ui/messages";
import { Icon } from "@open-document/ui/icons";
import { CachedThumbnail, useThumbnails } from "@open-document/ui/thumbnails";
import { slideActions } from "./pptx-slide-actions.js";
import { PptxSlideRail } from "./pptx-slide-rail.js";
import { presentationThumbnailVersion } from "../web/presentation-semantics.js";

export function PptxSlideList(props: PanelProps) {
  const {
    file: { editor },
    disabled,
    state,
  } = props;
  const query = editor.getSnapshot().data;
  const loadThumbnail = useCallback(
    (slide: string, revision: number, signal: AbortSignal) =>
      editor.preview({ slide, revision, signal }),
    [editor],
  );
  const version = useCallback(
    (slide: string) =>
      presentationThumbnailVersion(editor, slide, query.revision),
    [editor, query.revision],
  );
  const thumbnails = useThumbnails(
    loadThumbnail,
    query.slides.map(({ id }) => id),
    query.slide,
    query.revision,
    {
      paused:
        disabled ||
        !!state.document?.busy ||
        !!state.document?.dragging ||
        !!state.document?.stopped,
      version,
    },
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
  const canEdit = state.mode === "edit" && !state.document?.stopped;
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
  });
  const canMove = canEdit && !disabled && !query.slideOrderReason;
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
    const label = `${index + 1}. ${slide.title || t.slide}${slide.hidden ? ` (${t.hiddenSlide})` : ""}`;
    return (
      <div
        className="od-slide-entry"
        key={id}
        data-slide-id={id}
        data-drop={drop === id || undefined}
        onDragOver={(event) => {
          if (!canMove || !drag.current || drag.current.slide === id) return;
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
          if (!canMove || !source || source.slide === id) return;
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
        <button
          type="button"
          className="od-slide-select"
          disabled={disabled || !!state.document?.stopped}
          draggable={canMove && query.slides.length > 1}
          aria-keyshortcuts={canMove ? "Alt+ArrowUp Alt+ArrowDown" : undefined}
          aria-current={query.slide === id ? "page" : undefined}
          onClick={() => controller.run(() => editor.showSlide(id))}
          onDragStart={(event) => {
            if (!canMove || editor.getSnapshot().busy) {
              event.preventDefault();
              return;
            }
            drag.current = { slide: id, revision: query.revision };
            event.dataTransfer.effectAllowed = "move";
            event.dataTransfer.setData(
              "application/x-open-document-slide",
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
              !event.altKey ||
              (event.key !== "ArrowUp" && event.key !== "ArrowDown")
            )
              return;
            const target = index + (event.key === "ArrowUp" ? -1 : 1);
            if (target < 0 || target >= query.slides.length) return;
            const { busy, blocking } = editor.getSnapshot();
            if (blocking) return;
            event.preventDefault();
            controller.run(() =>
              editor.editSlides(
                { action: "move", index: target },
                id,
                busy ? undefined : query.revision,
              ),
            );
          }}
        >
          <CachedThumbnail
            cache={thumbnails}
            id={id}
            className="od-slide-preview"
            aspectRatio={query.width / query.height}
          />
          <span>{label}</span>
        </button>
        {canEdit && workspace && (
          <RibbonMenuTrigger
            handle={menuHandle}
            data-slide-id={id}
            aria-label={t.slideActions + " · " + label}
            className="od-slide-menu"
            disabled={disabled}
          >
            <Icon name="more-horizontal" />
          </RibbonMenuTrigger>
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
    <nav className="od-sidebar od-slide-list" aria-label={t.slide}>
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
            const actions = id && !disabled ? slideActions(props, id) : [];
            if (!trigger || !actions.length) {
              details.cancel();
              return;
            }
            setMenu({ file, trigger, actions });
          }}
        >
          {menu?.file === file && (
            <RibbonMenuPopup
              actions={menu.actions}
              portal={workspace.portal}
              disabled={disabled}
            />
          )}
        </RibbonMenuRoot>
      )}
      {sections.length > 0 && (
        <div className="od-section-actions">
          <button
            type="button"
            disabled={disabled}
            onClick={() => setCollapsed(new Set(sections.map((s) => s.id)))}
          >
            <Icon name="chevron-up" />
            {t.collapseSections}
          </button>
          <button
            type="button"
            disabled={disabled}
            onClick={() => setCollapsed(new Set())}
          >
            <Icon name="chevron-down" />
            {t.expandSections}
          </button>
        </div>
      )}
      {query.slides.filter((s) => !owned.has(s.id)).map((s) => page(s.id))}
      {sections.map((section) => {
        const folded = collapsed.has(section.id),
          name = section.name || t.defaultSection,
          id = `${prefix}-${section.id}`;
        return (
          <div key={section.id} role="group" aria-label={name}>
            <button
              type="button"
              className="od-section-heading"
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
            </button>
            <div id={id} className="od-section-pages" hidden={folded}>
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
          if (!contextSlideRef.current || disabled) details.cancel();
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
          if (!id || disabled) {
            contextSlideRef.current = undefined;
            return;
          }
          contextSlideRef.current = id;
          setContextSlide(id);
        }}
      />
      <RibbonContextMenuPopup
        actions={contextActions}
        label={t.slideActions}
        portal={workspace.portal}
        disabled={disabled}
      />
    </RibbonContextMenuRoot>
  );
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
    p.state.document?.stopped !== q.state.document?.stopped
  )
    return false;
  if (a === b) return true;
  // Pointer previews replace the core query while the slide rail usually stays identical.
  return (
    a.revision === b.revision &&
    a.slide === b.slide &&
    a.width === b.width &&
    a.height === b.height &&
    a.slideOrderReason === b.slideOrderReason &&
    a.slideVisibilityReason === b.slideVisibilityReason &&
    a.slides.length === b.slides.length &&
    a.slides.every((slide, i) => {
      const next = b.slides[i]!;
      return (
        slide.id === next.id &&
        slide.hidden === next.hidden &&
        slide.title === next.title
      );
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
    <section className="od-pptx-source-picker">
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
