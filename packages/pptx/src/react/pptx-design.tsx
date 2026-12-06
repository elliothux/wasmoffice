import { pptxReason } from "../web/presentation-messages.js";
import { useState } from "react";
import type { PanelProps } from "./panels.js";
import { messages } from "@open-document/ui/messages";
import { pptxSourceNameUnits } from "@open-document/wasm/engine-source";
import { PptxMasterText } from "./pptx-master-text.js";
import { Icon } from "@open-document/ui/icons";

export function PptxDesign({ controller, state, file, disabled }: PanelProps) {
  const query = file.format === "pptx" ? file.editor.query : undefined,
    t = messages(state.locale),
    choice = query?.editView.choices.find(
      (choice) => choice.id === query.slide,
    );
  const [name, setName] = useState(choice?.name ?? "");
  if (file.format !== "pptx" || !query || !choice) return null;
  const editor = file.editor,
    operations = query.editView.operations;
  return (
    <>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          controller.run(() =>
            editor.editSlides({ action: "sourceName", name }),
          );
        }}
      >
        <fieldset disabled={disabled}>
          <legend>
            <Icon name="folder-open" />
            {t.pptxSourceManagement}
          </legend>
          <label>
            {t.pptxSourceName}
            <input
              type="text"
              maxLength={pptxSourceNameUnits}
              value={name}
              disabled={!!operations.rename}
              onChange={(event) => setName(event.currentTarget.value)}
            />
          </label>
          <button
            type="submit"
            disabled={!!operations.rename}
            title={pptxReason(state.locale, operations.rename)}
          >
            <Icon name="pen" />
            {t.pptxRenameSource}
          </button>
          {(
            [
              ["addLayout", t.pptxAddLayout],
              ["copyLayout", t.pptxCopyLayout],
              ["deleteLayout", t.pptxDeleteLayout],
              ["addMaster", t.pptxAddMaster],
              ["copyMaster", t.pptxCopyMaster],
            ] as const
          ).map(([action, label]) => (
            <button
              key={action}
              type="button"
              disabled={!!operations[action]}
              title={pptxReason(state.locale, operations[action])}
              onClick={() =>
                controller.run(() => editor.editSlides({ action }))
              }
            >
              {label}
            </button>
          ))}
          {operations.deleteLayout && choice.kind === "layout" && (
            <p>{pptxReason(state.locale, operations.deleteLayout)}</p>
          )}
          {operations.copyLayout && choice.kind === "layout" && (
            <p>{pptxReason(state.locale, operations.copyLayout)}</p>
          )}
          {operations.copyMaster && choice.kind === "master" && (
            <p>{pptxReason(state.locale, operations.copyMaster)}</p>
          )}
          {choice.kind === "master" && (
            <>
              <button
                type="button"
                disabled={!!operations.deleteMaster}
                title={pptxReason(state.locale, operations.deleteMaster)}
                onClick={() =>
                  controller.run(() =>
                    editor.editSlides({ action: "deleteMaster" }),
                  )
                }
              >
                <Icon name="trash" />
                {t.pptxDeleteMaster}
              </button>
              {operations.deleteMaster && (
                <p>{pptxReason(state.locale, operations.deleteMaster)}</p>
              )}
            </>
          )}
        </fieldset>
      </form>
      <PptxMasterText
        key={query.slide}
        controller={controller}
        state={state}
        editor={editor}
        disabled={disabled}
      />
    </>
  );
}
