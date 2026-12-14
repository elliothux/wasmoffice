import { useState } from "react";
import type { PptxObject } from "../core/pptx-query.js";
import type { PresentationEditor } from "../web/presentation-editor.js";
import type { PptxObjectEdit } from "../web/pptx.js";
import type { EditorController, UiSnapshot } from "./context.js";
import { messages } from "@wasmoffice/ui/messages";
import {
  pptxDiagramLabelUnits,
  pptxDiagramTextUnits,
} from "@wasmoffice/wasm/engine-source";
import { Icon } from "@wasmoffice/ui/icons";

export function PptxDiagramLabels({
  diagram,
  controller,
  state,
  editor,
  disabled,
}: {
  diagram: NonNullable<PptxObject["diagram"]>;
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
}) {
  const chinese = state.locale.startsWith("zh");
  const [selected, select] = useState("");
  const [draft, setDraft] = useState<{ source: string; text: string }>();
  const node =
    diagram.nodes.find((item) => item.id === selected) ?? diagram.nodes[0];
  const source = node ? `${node.id}\0${node.text}` : "";
  const text = draft?.source === source ? draft.text : (node?.text ?? "");
  const siblings = diagram.nodes.filter((item) => item.parent === node?.parent);
  const siblingIndex = siblings.findIndex((item) => item.id === node?.id);
  const index = diagram.nodes.findIndex((item) => item.id === node?.id);
  const offset = diagram.nodes
    .slice(index + 1)
    .findIndex((item) => item.depth <= (node?.depth ?? 0));
  const end = offset < 0 ? diagram.nodes.length : index + 1 + offset;
  const branch = diagram.nodes.slice(index, end);
  const changeStructure = (
    operation: Extract<
      PptxObjectEdit,
      { action: "diagramStructure" }
    >["operation"],
  ) => {
    if (!node) return;
    controller.run(() =>
      editor.editObjects({
        action: "diagramStructure",
        node: node.id,
        operation,
        text: "",
      }),
    );
  };
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        if (node && !node.reason) {
          controller.run(() =>
            editor.editObjects({ action: "diagramText", node: node.id, text }),
          );
        }
      }}
    >
      <fieldset disabled={disabled || !!diagram.reason}>
        <legend>SmartArt</legend>
        {diagram.reason && <p>{diagram.reason}</p>}
        {node && (
          <>
            <label>
              {chinese ? "节点" : "Node"}
              <select
                value={node.id}
                onChange={(event) => select(event.currentTarget.value)}
              >
                {diagram.nodes.map((item) => (
                  <option key={item.id} value={item.id}>
                    {"\u00a0\u00a0".repeat(item.depth)}
                    {item.text || (chinese ? "空白节点" : "Empty node")}
                  </option>
                ))}
              </select>
            </label>
            <label>
              {chinese ? "节点文字" : "Node text"}
              <input
                value={text}
                maxLength={pptxDiagramLabelUnits}
                disabled={!!node.reason}
                onChange={(event) =>
                  setDraft({ source, text: event.currentTarget.value })
                }
              />
            </label>
            {node.reason && <p>{node.reason}</p>}
            <button
              type="submit"
              disabled={!!node.reason || text === node.text}
            >
              {chinese ? "更新节点" : "Update node"}
            </button>
            {diagram.structureReason ? (
              <p>{diagram.structureReason}</p>
            ) : (
              <>
                <button
                  type="button"
                  onClick={() => changeStructure("addSibling")}
                >
                  {chinese ? "添加同级节点" : "Add sibling"}
                </button>
                {diagram.hierarchy && (
                  <button
                    type="button"
                    disabled={node.depth >= 31}
                    onClick={() => changeStructure("addChild")}
                  >
                    {chinese ? "添加子节点" : "Add child"}
                  </button>
                )}
                <button
                  type="button"
                  disabled={branch.length === diagram.nodes.length}
                  onClick={() => changeStructure("delete")}
                >
                  {chinese ? "删除节点" : "Delete node"}
                </button>
                <button
                  type="button"
                  disabled={siblingIndex <= 0}
                  onClick={() => changeStructure("moveEarlier")}
                >
                  {chinese ? "前移节点" : "Move node earlier"}
                </button>
                <button
                  type="button"
                  disabled={siblingIndex >= siblings.length - 1}
                  onClick={() => changeStructure("moveLater")}
                >
                  {chinese ? "后移节点" : "Move node later"}
                </button>
                {diagram.hierarchy && (
                  <>
                    <button
                      type="button"
                      disabled={node.depth === 0}
                      onClick={() => changeStructure("promote")}
                    >
                      {chinese ? "升级节点" : "Promote node"}
                    </button>
                    <button
                      type="button"
                      disabled={
                        siblingIndex <= 0 ||
                        branch.some((item) => item.depth >= 31)
                      }
                      onClick={() => changeStructure("demote")}
                    >
                      {chinese ? "降级节点" : "Demote node"}
                    </button>
                  </>
                )}
              </>
            )}
          </>
        )}
      </fieldset>
    </form>
  );
}

export function PptxDiagram({
  controller,
  state,
  editor,
  disabled,
  box,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: PresentationEditor;
  disabled: boolean;
  box: { x: number; y: number; width: number; height: number };
}) {
  const t = messages(state.locale);
  const [template, setTemplate] =
    useState<Extract<PptxObjectEdit, { action: "insertDiagram" }>["template"]>(
      "process",
    );
  const [labels, setLabels] = useState("1\n2\n3");
  return (
    <form
      onSubmit={(event) => {
        event.preventDefault();
        controller.run(() =>
          editor.editObjects({
            action: "insertDiagram",
            template,
            items: labels.split("\n"),
            ...box,
          }),
        );
      }}
    >
      <fieldset disabled={disabled || !!editor.query.readOnlyReason}>
        <legend>
          <Icon name="shapes" />
          {t.insertDiagram}
        </legend>
        <label>
          {t.diagramTemplate}
          <select
            value={template}
            onChange={(event) => {
              const value = event.currentTarget.value;
              if (
                value === "process" ||
                value === "hierarchy" ||
                value === "cycle"
              )
                setTemplate(value);
            }}
          >
            <option value="process">{t.diagramProcess}</option>
            <option value="hierarchy">{t.diagramHierarchy}</option>
            <option value="cycle">{t.diagramCycle}</option>
          </select>
        </label>
        <label>
          {t.diagramItems}
          <textarea
            value={labels}
            maxLength={pptxDiagramTextUnits}
            onChange={(event) => setLabels(event.currentTarget.value)}
          />
        </label>
        <p>{t.diagramShapes}</p>
        <button type="submit">
          <Icon name="plus" />
          {t.insertDiagram}
        </button>
      </fieldset>
    </form>
  );
}
