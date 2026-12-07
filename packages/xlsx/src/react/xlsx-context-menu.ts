import type { RibbonAction } from "@open-document/ui/ribbon";
import type { IconName } from "@open-document/ui/icons";
import { messages, type MessageKey } from "@open-document/ui/messages";
import type { PanelProps } from "./context.js";
import { hasMultipleAreas } from "./xlsx-selection.js";

export const drawingPanels = {
  chart: { label: "editWorksheetChart", icon: "chart" },
  picture: { label: "editWorksheetPicture", icon: "image" },
  shape: { label: "editWorksheetShape", icon: "shapes" },
} as const;

export function drawingTaskPrefix(
  kind: keyof typeof drawingPanels,
  sheet: string,
) {
  return `${kind}:${encodeURIComponent(sheet)}:`;
}

function panelDrawing(props: PanelProps, target: EventTarget | null) {
  if (
    props.state.mode !== "edit" ||
    !(target instanceof HTMLButtonElement) ||
    !props.file.surface.contains(target)
  )
    return;
  const { drawingKind: kind, drawingId: id } = target.dataset;
  if (!id || (kind !== "picture" && kind !== "chart" && kind !== "shape"))
    return;
  const sheet = props.file.editor.currentState.sheet;
  if (props.file.editor.currentLayout?.sheet !== sheet) return;
  return {
    id,
    kind,
    sheet,
    task: drawingTaskPrefix(kind, sheet) + id,
    button: target,
  } as const;
}

export function xlsxDrawingAction(
  props: PanelProps,
  target: EventTarget | null,
  event?: MouseEvent,
): RibbonAction | undefined {
  const { controller, file, state, workspace } = props;
  const drawing = panelDrawing(props, target);
  if (!drawing || !workspace) return;
  const { id, sheet, task } = drawing;
  if (drawing.kind !== "chart") {
    if (event?.type === "click") return;
    return {
      label: messages(state.locale)[drawingPanels[drawing.kind].label],
      icon: drawingPanels[drawing.kind].icon,
      disabled: !!state.document?.recoveryNeeded || state.loading,
      run: () => {
        if (
          drawing.kind === "shape" &&
          event?.type === "dblclick" &&
          file.editor.currentLayout?.objects.some(
            (object) => object.id === id && object.canEditText,
          )
        ) {
          if (workspace.task?.startsWith("shape:"))
            workspace.showTask(undefined);
          controller.run(() => file.editor.editShapeText(id, drawing.button));
        } else workspace.showTask(task);
      },
    };
  }
  const { editor } = file;
  if (event?.type === "click" && workspace.task !== task) return;
  return {
    label: messages(state.locale).editWorksheetChart,
    icon: "chart",
    disabled: !!state.document?.recoveryNeeded || state.loading,
    run: () => {
      if (!event) {
        workspace.showTask(task);
        return;
      }
      const { revision } = editor.currentState;
      const isCurrent = () => {
        const current = controller.getUiSnapshot();
        return (
          current.file === file &&
          current.mode === "edit" &&
          editor.currentState.sheet === sheet &&
          editor.currentState.revision === revision
        );
      };
      const selection = editor.objects
        .chartSeriesAt(id, event.clientX, event.clientY)
        .then(
          (series) => (isCurrent() ? series : null),
          (error: unknown) => {
            if (controller.getUiSnapshot().file === file)
              controller.report(error);
            return null;
          },
        );
      workspace.showTask(task, selection);
    },
  };
}

export function xlsxDrawingContextActions(
  props: PanelProps,
  target: EventTarget | null,
): readonly RibbonAction[] | undefined {
  const drawing = panelDrawing(props, target);
  if (!drawing) return undefined;
  const { controller, file, state, workspace } = props;
  const { editor } = file;
  const t = messages(state.locale);
  const disabled =
    props.disabled || !!state.document?.recoveryNeeded || state.loading;
  const { id, kind, task } = drawing;
  const order = (
    direction: "front" | "forward" | "backward" | "back",
    label: string,
    icon: IconName,
  ): RibbonAction => ({
    label,
    icon,
    disabled,
    run: () =>
      controller.run(() =>
        editor.objects.editSheet({
          action: "drawingOrder",
          objectId: id,
          direction,
        }),
      ),
  });
  return [
    {
      label: t.cutDrawing,
      icon: "cut",
      disabled,
      run: () => controller.run(() => editor.clipboard.cutDrawing(id)),
    },
    {
      label: t.copyDrawing,
      icon: "copy",
      disabled,
      run: () => controller.run(() => editor.clipboard.copyDrawing(id)),
    },
    {
      label: t.duplicateObject,
      icon: "copy",
      disabled,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({
            action: "duplicateDrawing",
            objectId: id,
          }),
        ),
    },
    order("front", t.bringFront, "bring-to-front"),
    order("forward", t.bringForward, "bring-forward"),
    order("backward", t.sendBackward, "send-backward"),
    order("back", t.sendBack, "send-to-back"),
    {
      label: t.deleteObject,
      icon: "trash",
      disabled,
      run: () =>
        controller.run(async () => {
          if (kind === "picture") await editor.objects.deletePicture(id);
          else if (kind === "chart") await editor.objects.deleteChart(id);
          else await editor.objects.deleteShape(id);
          if (workspace?.task === task) workspace.showTask(undefined);
        }),
    },
  ];
}

export function xlsxDrawingEscape(
  props: PanelProps,
  target: EventTarget | null,
): boolean {
  const drawing = panelDrawing(props, target);
  if (!drawing || !props.workspace || props.workspace.task !== drawing.task)
    return false;
  props.workspace.showTask(undefined);
  drawing.button.focus({ preventScroll: true });
  return true;
}

export function xlsxContextActions(
  props: PanelProps,
  panelAction: (
    task: "format" | "dimensions" | "review" | "find",
  ) => RibbonAction,
): RibbonAction[] {
  const { controller, file, state } = props;
  if (state.mode === "view") return [panelAction("find")];
  const { editor } = file;
  const query = editor.currentState;
  const t = messages(state.locale);
  const blocked =
    props.disabled || !!state.document?.recoveryNeeded || state.loading;
  const multi = hasMultipleAreas(query.selection);
  const dimBlocked = blocked || multi || !!query.dimensions.readOnlyReason;
  const range = query.selection.range;
  const rowCount = range.bottom - range.top + 1;
  const colCount = range.right - range.left + 1;
  const merging = query.merging;
  const mergeTarget =
    merging.ranges.length > 1
      ? { ranges: merging.ranges }
      : { range: merging.range };
  const discardCount = merging.discarded + merging.discardedNotes;
  const mergeAction: RibbonAction = merging.merged
    ? {
        label: t.unmerge,
        icon: "table-cells",
        disabled: blocked || !!merging.unmergeReason,
        run: () =>
          controller.run(() =>
            editor.objects.editSheet({ action: "unmerge", ...mergeTarget }),
          ),
      }
    : {
        label: t.mergeCells,
        icon: "table-cells",
        disabled: blocked || !!merging.mergeReason,
        run: () => {
          if (discardCount > 0) {
            props.workspace?.showTask("format");
            return;
          }
          controller.run(() =>
            editor.objects.editSheet({
              action: "merge",
              ...mergeTarget,
              discard: false,
            }),
          );
        },
      };
  return [
    {
      label: t.cutCells,
      icon: "cut",
      disabled: blocked,
      run: () => controller.run(() => editor.clipboard.copyCells(true)),
    },
    {
      label: t.pasteCells,
      icon: "paste",
      disabled: blocked,
      run: () =>
        controller.run(() => editor.clipboard.pasteCells("all", false)),
    },
    {
      label: t.pasteCellValues,
      icon: "paste",
      disabled: blocked,
      run: () =>
        controller.run(() => editor.clipboard.pasteCells("values", false)),
    },
    {
      label: t.insertRows,
      icon: "plus",
      disabled: dimBlocked,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({
            action: "insertRows",
            first: range.top,
            count: rowCount,
          }),
        ),
    },
    {
      label: t.insertColumns,
      icon: "plus",
      disabled: dimBlocked,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({
            action: "insertColumns",
            first: range.left,
            count: colCount,
          }),
        ),
    },
    {
      label: t.deleteRows,
      icon: "trash",
      disabled: dimBlocked,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({
            action: "deleteRows",
            first: range.top,
            count: rowCount,
          }),
        ),
    },
    {
      label: t.deleteColumns,
      icon: "trash",
      disabled: dimBlocked,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({
            action: "deleteColumns",
            first: range.left,
            count: colCount,
          }),
        ),
    },
    mergeAction,
    {
      label: t.clear,
      icon: "eraser",
      disabled: blocked,
      run: () => controller.run(() => editor.clear()),
    },
    {
      label: t.clearFormats,
      icon: "remove-format",
      disabled: blocked,
      run: () => controller.run(() => editor.clear("formats")),
    },
    panelAction("format"),
    panelAction("dimensions"),
    panelAction("review"),
    panelAction("find"),
  ];
}

export type XlsxPanelLabelKey = MessageKey;
