import { CatalogButton, useCatalogLocked } from "@wasmoffice/ui/catalog-button";
import { useRef, useState } from "react";
import {
  RibbonContextMenuPopup,
  RibbonContextMenuRoot,
  RibbonContextMenuTrigger,
  type RibbonAction,
} from "@wasmoffice/ui/ribbon";
import { messages } from "@wasmoffice/ui/messages";
import { Icon } from "@wasmoffice/ui/icons";
import { xlsxWorksheetCount } from "@wasmoffice/wasm/engine-source";
import type { SpreadsheetEditor } from "../web/spreadsheet-editor.js";
import {
  preserveGridDraft,
  type EditorController,
  type UiSnapshot,
} from "./context.js";

export function XlsxSheetStrip({
  controller,
  state,
  editor,
  disabled,
  manage,
  portal,
  onOpenPanel,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: SpreadsheetEditor;
  disabled: boolean;
  manage?: (() => void) | undefined;
  portal?: HTMLElement | undefined;
  onOpenPanel?: ((task: "sheets" | "review") => void) | undefined;
}) {
  const t = messages(state.locale);
  const locked = () => controller.store.get("interactionLock").disabled;
  const query = editor.currentState;
  const visible = query.sheets.filter((sheet) => sheet.state === "visible");
  const contextSheetRef = useRef<string | undefined>(undefined);
  const [contextSheet, setContextSheet] = useState<string | undefined>(
    undefined,
  );
  const canEdit =
    state.mode === "edit" && !state.document?.recoveryNeeded && !!portal;
  const targetId =
    query.sheets.find((sheet) => sheet.id === contextSheet)?.id ?? query.sheet;
  const targetPosition = query.sheets.findIndex(
    (sheet) => sheet.id === targetId,
  );
  const activateAndOpen = (task: "sheets" | "review") => {
    if (targetId === query.sheet) {
      onOpenPanel?.(task);
      return;
    }
    controller.run(async () => {
      await editor.objects.select("A1", targetId);
      onOpenPanel?.(task);
    });
  };
  const contextActions: RibbonAction[] = [
    {
      label: t.addSheet,
      icon: "plus",
      disabled:
        query.sheets.length >= xlsxWorksheetCount || !!query.sheetEditReason,
      run: () =>
        controller.run(() => editor.objects.editSheet({ action: "add" })),
    },
    {
      label: t.copySheet,
      icon: "copy",
      disabled:
        query.sheets.length >= xlsxWorksheetCount || !!query.sheetCopyReason,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({ action: "copy" }, targetId),
        ),
    },
    {
      label: t.renameSheet,
      icon: "pen",
      disabled: !!query.sheetRenameReason,
      run: () => activateAndOpen("sheets"),
    },
    {
      label: t.sheetEarlier,
      icon: "chevron-up",
      disabled: targetPosition <= 0 || !!query.sheetEditReason,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet(
            { action: "move", index: targetPosition - 1 },
            targetId,
          ),
        ),
    },
    {
      label: t.sheetLater,
      icon: "chevron-down",
      disabled:
        targetPosition < 0 ||
        targetPosition >= query.sheets.length - 1 ||
        !!query.sheetEditReason,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet(
            { action: "move", index: targetPosition + 1 },
            targetId,
          ),
        ),
    },
    {
      label: t.hideSheet,
      icon: "eye-off",
      disabled: visible.length <= 1 || !!query.sheetEditReason,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet(
            { action: "visibility", state: "hidden" },
            targetId,
          ),
        ),
    },
    {
      label: t.manageSheets,
      icon: "file-spreadsheet",
      disabled: false,
      run: () => onOpenPanel?.("sheets"),
    },
    {
      label: t.sheetProtection,
      icon: "lock",
      disabled: false,
      run: () => activateAndOpen("review"),
    },
    {
      label: t.deleteSheet,
      icon: "trash",
      disabled: visible.length <= 1 || !!query.sheetDeleteReason,
      run: () =>
        controller.run(() =>
          editor.objects.editSheet({ action: "delete" }, targetId),
        ),
    },
  ];
  const nav = (
    <nav
      className="wasmoffice-sheets"
      aria-label={t.sheet}
      onMouseDown={preserveGridDraft}
    >
      {visible.map((sheet) => (
        <CatalogButton
          controller={controller}
          type="button"
          key={sheet.id}
          data-sheet-id={sheet.id}
          navigation
          aria-current={sheet.id === query.sheet ? "page" : undefined}
          disabled={disabled}
          onClick={() => controller.run(() => editor.showSheet(sheet.id))}
        >
          {sheet.name}
        </CatalogButton>
      ))}
      {manage && (
        <div className="wasmoffice-sheets-actions">
          <CatalogButton
            controller={controller}
            type="button"
            className="wasmoffice-icon-command"
            aria-label={t.addSheet}
            title={t.addSheet}
            disabled={
              disabled ||
              query.sheets.length >= xlsxWorksheetCount ||
              !!query.sheetEditReason
            }
            onClick={() =>
              controller.run(() => editor.objects.editSheet({ action: "add" }))
            }
          >
            <Icon name="plus" />
          </CatalogButton>
          <CatalogButton
            controller={controller}
            type="button"
            className="wasmoffice-icon-command"
            aria-label={t.manageSheets}
            title={t.manageSheets}
            disabled={disabled}
            onClick={manage}
          >
            <Icon name="more-horizontal" />
          </CatalogButton>
        </div>
      )}
    </nav>
  );
  if (!canEdit || !portal) return nav;
  return (
    <RibbonContextMenuRoot
      onOpenChange={(open, details) => {
        if (open) {
          if (!contextSheetRef.current || locked()) details.cancel();
          return;
        }
        contextSheetRef.current = undefined;
      }}
    >
      <RibbonContextMenuTrigger
        render={nav}
        onContextMenuCapture={(event) => {
          const entry =
            event.target instanceof Element
              ? event.target.closest<HTMLElement>("[data-sheet-id]")
              : null;
          const id = entry?.getAttribute("data-sheet-id") ?? undefined;
          if (!id || locked()) {
            contextSheetRef.current = undefined;
            return;
          }
          contextSheetRef.current = id;
          setContextSheet(id);
        }}
      />
      <SheetContextMenu
        controller={controller}
        actions={contextActions}
        label={t.sheetActions}
        portal={portal}
        disabled={disabled}
      />
    </RibbonContextMenuRoot>
  );
}

function SheetContextMenu({
  controller,
  disabled,
  ...props
}: Parameters<typeof RibbonContextMenuPopup>[0] & {
  controller: EditorController;
}) {
  const locked = useCatalogLocked(controller);
  return <RibbonContextMenuPopup {...props} disabled={disabled || locked} />;
}
