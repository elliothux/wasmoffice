import { objectSelectionReason } from "@wasmoffice/pptx/web";
import { pptxReason } from "@wasmoffice/pptx/web";
export type { PanelProps } from "./context.js";
import type { PanelProps } from "./context.js";
import {
  EditorCommandButton,
  EditorFontControls,
  EditorPanel,
} from "@wasmoffice/ui";
import { Command, Group, NativeSlot } from "@wasmoffice/ui/controls";
import { Icon, type IconName } from "@wasmoffice/ui/icons";
import { RibbonActions, type RibbonAction } from "@wasmoffice/ui/ribbon";
import { messages, type MessageKey } from "@wasmoffice/ui/messages";
import { editorFontFamilies, type RibbonTab } from "@wasmoffice/ui/types";
import { pptxSlideCountLimit } from "@wasmoffice/wasm/engine-source";
import { PptxDesign } from "./pptx-design.js";
import { PptxGuides, PptxSnapping } from "./pptx-guides.js";
import { PptxObjects } from "./pptx-objects.js";
import { PptxArrange, PptxFrame, PptxTransform } from "./pptx-arrange.js";
import { PptxAlignment } from "./pptx-alignment.js";
import { PptxSearch } from "./pptx-search.js";
import { PptxTheme, PptxThemeFonts } from "./pptx-theme.js";
import { PptxBackground, PptxSize, PptxSlideLayout } from "./pptx-page.js";
import { PptxFooter } from "./pptx-footer.js";
import { PptxSections } from "./pptx-sections.js";
import { PptxComments } from "./pptx-comments.js";
import { PptxViewSelector } from "./pptx-slides.js";
import { PptxImport } from "./pptx-import.js";
import { PptxShow } from "./pptx-show.js";
import { PptxTransitionForm } from "./pptx-transition.js";
import { PptxAnimations } from "./pptx-animations.js";
import { slideActions } from "./pptx-slide-actions.js";
import { pptxTextToggles } from "./pptx-format.js";

const tabs = [
  { id: "edit", label: "homeTab" },
  { id: "insert", label: "insertTabLabel" },
  { id: "design", label: "designTab" },
  { id: "animations", label: "animationTab" },
  { id: "review", label: "reviewTab" },
  { id: "view", label: "view", readOnly: true },
] as const satisfies readonly RibbonTab[];

export function pptxTabs(props?: PanelProps): readonly RibbonTab[] {
  const query = props?.file.editor.getSnapshot().data;
  const selected = query?.objects.find(
    (object) => object.id === query.selection.object,
  );
  if (!selected) return tabs;
  return [
    ...tabs,
    {
      id: "object",
      label: selected.kind === "image" ? "pictureTab" : "objectTools",
      contextual: true,
    },
  ];
}

const labels = {
  insert: "insertObject",
  import: "importSlidesTask",
  objects: "objects",
  arrange: "arrangeObjects",
  find: "findReplace",
  layout: "slideLayout",
  background: "slideBackground",
  design: "designTab",
  sections: "sections",
  transitions: "transitionTab",
  animations: "animationTab",
  show: "presentationSettings",
  view: "slideMaster",
  guides: "pptxGuideSettings",
  review: "reviewTab",
} as const satisfies Record<string, MessageKey>;

type Task = keyof typeof labels;
const icons = {
  insert: "shapes",
  import: "upload",
  objects: "inspector-panel",
  arrange: "align-objects-left",
  find: "search",
  layout: "presentation",
  background: "background-color",
  design: "palette",
  sections: "list-nested",
  transitions: "ease-out",
  animations: "sparkles",
  show: "play",
  view: "file-preview",
  guides: "ruler",
  review: "comment-count",
} as const satisfies Record<Task, IconName>;

function taskAction(props: PanelProps, task: Task): RibbonAction {
  const { state, workspace } = props;
  return {
    label: messages(state.locale)[labels[task]],
    icon: icons[task],
    disabled: state.loading,
    pressed: workspace?.task === task,
    run: () => workspace?.showTask(task),
  };
}

export function pptxContextActions(props: PanelProps): readonly RibbonAction[] {
  const { controller, state, file, disabled } = props;
  const t = messages(state.locale);
  const find = taskAction(props, "find");
  if (state.mode === "view") return [find];
  const { editor } = file;
  const query = editor.getSnapshot().data;
  const normal = query.editView.kind === "slide";
  if (query.selection.object) {
    const selectedObjects = query.objects.filter((object) =>
      query.selection.objects.includes(object.id),
    );
    const first = selectedObjects[0];
    const sameParent = selectedObjects.every(
      (object) => object.parent === first?.parent,
    );
    const duplicateReason = selectedObjects.find(
      (object) => object.duplicateReason,
    )?.duplicateReason;
    const deleteReason = selectedObjects.find(
      (object) => object.deleteReason,
    )?.deleteReason;
    const arrangeReason = selectedObjects.find(
      (object) => object.arrangeReason || object.transformReason,
    );
    const objectMode = query.selection.mode === "object";
    const actions: RibbonAction[] = [
      {
        label: t.duplicateObject,
        icon: "copy",
        disabled: disabled || !objectMode || !!duplicateReason,
        run: () =>
          controller.run(() =>
            editor.editObjects({ action: "duplicate", dx: 12, dy: 12 }),
          ),
      },
      {
        label: t.deleteObject,
        icon: "trash",
        disabled: disabled || !objectMode || !!deleteReason,
        run: () =>
          controller.run(() => editor.editObjects({ action: "delete" })),
      },
      {
        label: t.bringFront,
        icon: "bring-to-front",
        disabled: disabled || !objectMode || !sameParent || !!arrangeReason,
        run: () =>
          controller.run(() =>
            editor.editObjects({ action: "layer", order: "front" }),
          ),
      },
      {
        label: t.sendBack,
        icon: "send-to-back",
        disabled: disabled || !objectMode || !sameParent || !!arrangeReason,
        run: () =>
          controller.run(() =>
            editor.editObjects({ action: "layer", order: "back" }),
          ),
      },
    ];
    if (query.selection.objects.length > 1) {
      actions.push({
        label: t.groupObjects,
        icon: "group",
        disabled: disabled || !!query.groupReason,
        run: () =>
          controller.run(() => editor.editObjects({ action: "group" })),
      });
    }
    if (!query.ungroupReason) {
      actions.push({
        label: t.ungroupObjects,
        icon: "ungroup",
        disabled,
        run: () =>
          controller.run(() => editor.editObjects({ action: "ungroup" })),
      });
    }
    actions.push(
      taskAction(props, "objects"),
      taskAction(props, "arrange"),
      find,
    );
    return actions;
  }
  return [
    ...(normal
      ? [
          {
            label: t.addSlide,
            icon: "file-plus" as const,
            disabled:
              disabled ||
              query.slides.length >= pptxSlideCountLimit ||
              !!query.slideOrderReason,
            run: () =>
              controller.run(() => editor.editSlides({ action: "add" })),
          },
        ]
      : []),
    taskAction(props, "insert"),
    ...(normal ? [taskAction(props, "layout")] : []),
    taskAction(props, "background"),
    find,
  ];
}

export function FormatCommands(props: PanelProps & { tab: string }) {
  const { controller, state, file, disabled, tab, workspace } = props;
  const t = messages(state.locale);
  const { editor } = file;
  const query = editor.getSnapshot().data;
  if (!workspace) return null;
  const show = (id: Task) => {
    const action = taskAction(props, id);
    return (
      <Command
        key={id}
        label={action.label}
        icon={action.icon}
        action={action.run}
        disabled={!!action.disabled}
        pressed={action.pressed}
      />
    );
  };
  const normal = query.editView.kind === "slide";
  const master = query.editView.choices.find(
    (choice) =>
      choice.id === (normal ? query.slideLayout.current : query.slide),
  )?.master;
  const showMaster = (
    <Command
      label={t.slideMaster}
      icon={icons.view}
      disabled={disabled || !!query.editView.reason}
      action={() =>
        controller.run(async () => {
          if (master && master !== query.slide) await editor.showSlide(master);
          workspace.showTask("view");
        })
      }
    />
  );
  switch (tab) {
    case "edit":
      if (state.mode === "view")
        return <Group label={t.documentTools}>{show("find")}</Group>;
      if (!normal)
        return (
          <Group label={t.documentTools}>
            {showMaster}
            {show("design")}
            {show("background")}
            {show("objects")}
          </Group>
        );
      return (
        <>
          <Group label={t.manageSlides}>
            <Command
              label={t.addSlide}
              icon="file-plus"
              disabled={
                disabled ||
                query.slides.length >= pptxSlideCountLimit ||
                !!query.slideOrderReason
              }
              action={() =>
                controller.run(() => editor.editSlides({ action: "add" }))
              }
            />
            {show("layout")}
            {show("sections")}
          </Group>
          <Group label={t.documentTools}>
            {show("objects")}
            {show("find")}
          </Group>
          <RibbonActions
            portal={workspace.portal}
            label={t.slideActions}
            more={t.moreActions}
            actions={slideActions(
              props,
              query.slides.findIndex((slide) => slide.id === query.slide),
            )}
          />
        </>
      );
    case "insert": {
      const insertDisabled = disabled || !!query.readOnlyReason;
      return (
        <>
          <Group label={t.insertObject}>
            <Command
              label={t.textBox}
              icon="text"
              disabled={insertDisabled}
              action={() =>
                controller.run(() =>
                  editor.editObjects({
                    action: "insert",
                    kind: "text",
                    x: 96,
                    y: 96,
                    width: 240,
                    height: 96,
                    text: "",
                  }),
                )
              }
            />
            <Command
              label={t.rectangle}
              icon="shapes"
              disabled={insertDisabled}
              action={() =>
                controller.run(() =>
                  editor.editObjects({
                    action: "insert",
                    kind: "rect",
                    x: 96,
                    y: 96,
                    width: 180,
                    height: 110,
                    text: "",
                  }),
                )
              }
            />
            <Command
              label={t.ellipse}
              icon="shapes"
              disabled={insertDisabled}
              action={() =>
                controller.run(() =>
                  editor.editObjects({
                    action: "insert",
                    kind: "ellipse",
                    x: 120,
                    y: 120,
                    width: 140,
                    height: 140,
                    text: "",
                  }),
                )
              }
            />
            <Command
              label={t.lineShape}
              icon="shapes"
              disabled={insertDisabled}
              action={() =>
                controller.run(() =>
                  editor.editObjects({
                    action: "insert",
                    kind: "line",
                    x: 96,
                    y: 160,
                    width: 200,
                    height: 0,
                    text: "",
                  }),
                )
              }
            />
            <Command
              label={t.insertTable}
              icon="table-plus"
              disabled={insertDisabled}
              action={() =>
                controller.run(() =>
                  editor.editObjects({
                    action: "insertTable",
                    rows: 2,
                    columns: 2,
                    x: 96,
                    y: 96,
                    width: 320,
                    height: 120,
                  }),
                )
              }
            />
          </Group>
          <Group label={t.insertTabLabel}>
            {show("insert")}
            {normal && show("import")}
          </Group>
        </>
      );
    }
    case "design":
      return (
        <Group label={t.designTab}>
          {normal && show("layout")}
          {show("background")}
          {show("design")}
        </Group>
      );
    case "animations":
      return (
        normal && (
          <Group label={t.animationTab}>
            {show("transitions")}
            {show("animations")}
          </Group>
        )
      );
    case "review":
      return (
        <Group label={t.reviewTab}>
          {normal && show("review")}
          {show("find")}
        </Group>
      );
    case "view":
      return (
        <Group label={t.view}>
          {showMaster}
          {state.mode === "edit" && show("guides")}
          {normal && show("show")}
          {show("find")}
        </Group>
      );
    case "object":
      return (
        <>
          {!query.formatting.reason && (
            <Group label={t.textFormat}>
              <EditorFontControls
                commands={controller.commands}
                locale={state.locale}
                families={editorFontFamilies(controller)}
                family={query.formatting.font}
                size={query.formatting.size}
                minSize={1}
                maxSize={1024}
                sizeStep={0.01}
                disabled={disabled || state.saving}
                apply={(change, target) =>
                  controller.run(() =>
                    editor.editObjects(
                      {
                        action: "textFormat",
                        format:
                          "family" in change ? { font: change.family } : change,
                      },
                      () => controller.commands.assertTarget(target),
                    ),
                  )
                }
              />
              {pptxTextToggles.map((id) => (
                <EditorCommandButton key={id} id={id} iconOnly />
              ))}
            </Group>
          )}
          <Group label={t.objectTools}>
            {show("objects")}
            {show("arrange")}
            <Command
              label={t.groupObjects}
              disabled={disabled || !!query.groupReason}
              action={() =>
                controller.run(() => editor.editObjects({ action: "group" }))
              }
            >
              <Icon name="group" />
            </Command>
            <Command
              label={t.ungroupObjects}
              disabled={disabled || !!query.ungroupReason}
              action={() =>
                controller.run(() => editor.editObjects({ action: "ungroup" }))
              }
            >
              <Icon name="ungroup" />
            </Command>
          </Group>
        </>
      );
    default:
      return null;
  }
}

export function Properties(props: PanelProps) {
  const { controller, state, file, disabled, workspace } = props;
  const task = workspace?.task;
  if (!task || !Object.hasOwn(labels, task)) return null;
  if (
    state.mode === "view" &&
    task !== "find" &&
    task !== "show" &&
    task !== "view"
  )
    return null;
  const t = messages(state.locale);
  const { editor } = file;
  const snapshot = editor.getSnapshot();
  const query = snapshot.data;
  const readUnavailable =
    state.loading ||
    snapshot.paused ||
    snapshot.recoveryNeeded ||
    snapshot.closed ||
    snapshot.composition ||
    snapshot.dragging;
  const readDisabled = readUnavailable || editor.pendingDocumentCommands > 0;
  const form = { controller, state, editor, disabled };
  const base = { controller, state, file, disabled };
  const normal = query.editView.kind === "slide";
  const selected = query.objects.find(
    (object) => object.id === query.selection.object,
  );
  const reason = selected && objectSelectionReason(selected);
  const textReason = pptxReason(state.locale, selected?.textReadOnlyReason);
  const owner =
    selected?.kind === "image" && query.selection.objects.length === 1
      ? query.editView.choices.find(
          (choice) =>
            choice.id !== query.slide &&
            selected.id.startsWith(choice.id + "#"),
        )
      : undefined;
  const selectedTask = task as Task;
  const objectTarget = query.selection.objects.join("\0");
  let content: React.ReactNode;
  switch (selectedTask) {
    case "insert":
      content = <PptxObjects {...form} task="insert" />;
      break;
    case "import":
      content = <PptxImport {...form} />;
      break;
    case "objects":
      content = (
        <>
          <NativeSlot
            node={editor.objectList}
            onMount={editor.flushObjectList}
          />
          {selected && (
            <>
              <div className="flex gap-1" role="group" aria-label={t.edit}>
                <button
                  type="button"
                  disabled={disabled}
                  aria-pressed={query.selection.mode === "object"}
                  onClick={() =>
                    controller.run(() =>
                      editor.selectObjects(
                        query.selection.objects,
                        query.selection.object,
                      ),
                    )
                  }
                >
                  <Icon name="selection" />
                  {t.objectMode}
                </button>
                <button
                  type="button"
                  disabled={disabled || !!selected.textReadOnlyReason}
                  title={textReason || undefined}
                  aria-description={textReason || undefined}
                  aria-pressed={query.selection.mode === "text"}
                  onClick={() =>
                    controller.run(() =>
                      editor.select(query.selection.object, "text"),
                    )
                  }
                >
                  <Icon name="text" />
                  {t.textMode}
                </button>
              </div>
              {owner ? (
                <section>
                  <p>
                    {owner.kind === "master"
                      ? t.pptxMasterPictureHint
                      : t.pptxLayoutPictureHint}
                  </p>
                  <button
                    type="button"
                    disabled={readDisabled || !!query.editView.reason}
                    onClick={() =>
                      controller.run(async () => {
                        await editor.showSlide(owner.id);
                        await editor.select(selected.id);
                      })
                    }
                  >
                    {owner.kind === "master"
                      ? t.pptxEditMasterPicture
                      : t.pptxEditLayoutPicture}
                  </button>
                </section>
              ) : (
                reason && <p>{pptxReason(state.locale, reason)}</p>
              )}
              <PptxObjects {...form} task="object" />
            </>
          )}
        </>
      );
      break;
    case "arrange":
      content = (
        <>
          <PptxFrame key={`frame:${objectTarget}`} {...form} />
          <PptxAlignment {...form} />
          <PptxArrange key={`arrange:${objectTarget}`} {...form} />
          <PptxTransform key={`transform:${objectTarget}`} {...form} />
        </>
      );
      break;
    case "find":
      content = (
        <PptxSearch
          {...form}
          disabled={readUnavailable || snapshot.blocking > 0}
        />
      );
      break;
    case "layout":
      content = normal && <PptxSlideLayout key={query.slide} {...base} />;
      break;
    case "background":
      content = <PptxBackground key={query.slide} {...base} />;
      break;
    case "design":
      content = normal ? (
        <>
          <PptxTheme {...base} />
          <PptxThemeFonts {...base} />
          <PptxSize {...base} />
          <PptxFooter key={query.slide} {...base} />
        </>
      ) : (
        <PptxDesign key={query.slide} {...base} />
      );
      break;
    case "sections":
      content = normal && <PptxSections key={query.slide} {...form} />;
      break;
    case "transitions":
      content = normal && <PptxTransitionForm key={query.slide} {...form} />;
      break;
    case "animations":
      content = normal && <PptxAnimations key={query.slide} {...form} />;
      break;
    case "review":
      content = normal && <PptxComments key={query.slide} {...base} />;
      break;
    case "show":
      content = normal && <PptxShow {...form} disabled={readDisabled} />;
      break;
    case "view":
      content = <PptxViewSelector {...props} disabled={readUnavailable} />;
      break;
    case "guides":
      content = (
        <>
          <PptxGuides key={query.editView.slide} {...base} />
          <PptxSnapping key={`snapping:${query.slide}`} {...base} />
        </>
      );
      break;
  }
  if (!content) return null;
  return (
    <EditorPanel
      key={selectedTask}
      label={t[labels[selectedTask]]}
      icon={icons[selectedTask]}
      closeLabel={t.closePanel}
      close={() => {
        workspace?.showTask(undefined);
        editor.focus();
      }}
    >
      {content}
    </EditorPanel>
  );
}
