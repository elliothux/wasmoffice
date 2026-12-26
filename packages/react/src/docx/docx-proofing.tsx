import { useState, useSyncExternalStore, type KeyboardEvent } from "react";
import { Command, Group } from "@wasmoffice/ui/controls";
import type { DocumentEditor } from "@wasmoffice/docx/web";
import type { EditorController, UiSnapshot } from "./context.js";

/** Scoped DOCX proofing panel with keyboard navigation and conflict choices. */
export function DocxProofingPanel({
  controller,
  state,
  editor,
  disabled,
}: {
  controller: EditorController;
  state: UiSnapshot;
  editor: DocumentEditor;
  disabled: boolean;
}) {
  const zh = state.locale === "zh-CN";
  const [language, setLanguage] = useState("und");
  const proofing = useSyncExternalStore(
    (listener) => editor.proofing.subscribe(listener),
    () => editor.proofing.getState(),
  );
  const snapshot = editor.getSnapshot();
  const hasProvider = editor.proofing.hasProvider();
  const visible = proofing.suggestions.filter(
    (item) => !proofing.ignoredIds.includes(item.id),
  );
  const activeIndex = Math.max(
    0,
    visible.findIndex((item) => item.id === proofing.activeSuggestionId),
  );
  const activeItem = visible[activeIndex];
  const stale =
    proofing.revision !== null && proofing.revision !== snapshot.revision;

  const moveFocus = (event: KeyboardEvent<HTMLDivElement>): void => {
    if (visible.length === 0) return;
    if (event.key === "ArrowDown") {
      event.preventDefault();
      const next = visible[(activeIndex + 1) % visible.length]!;
      editor.proofing.select(next.id);
    } else if (event.key === "ArrowUp") {
      event.preventDefault();
      const next =
        visible[(activeIndex - 1 + visible.length) % visible.length]!;
      editor.proofing.select(next.id);
    } else if (event.key === "Home") {
      event.preventDefault();
      editor.proofing.select(visible[0]!.id);
    } else if (event.key === "End") {
      event.preventDefault();
      editor.proofing.select(visible[visible.length - 1]!.id);
    } else if (
      event.key === "Enter" &&
      activeItem?.valid &&
      !stale &&
      !disabled
    ) {
      event.preventDefault();
      controller.run(() => editor.proofing.apply(activeItem.id));
    } else if (
      (event.key === "Delete" || event.key === "Backspace") &&
      activeItem
    ) {
      event.preventDefault();
      editor.proofing.ignore(activeItem.id);
    }
  };

  return (
    <Group label={zh ? "校对建议" : "Proofing"}>
      {!hasProvider && (
        <p role="note">
          {zh
            ? "未配置校对服务（ProofingProvider）。宿主注入后可校对选中文本。"
            : "No ProofingProvider is configured. Inject one from the host to proofread the selected range."}
        </p>
      )}
      <label>
        {zh ? "语言标签" : "Language"}
        <input
          type="text"
          value={language}
          disabled={disabled || proofing.status === "loading"}
          onChange={(event) => setLanguage(event.currentTarget.value)}
        />
      </label>
      <div className="flex flex-wrap gap-1">
        <Command
          label={zh ? "校对选区" : "Proofread selection"}
          icon="list-checks"
          disabled={disabled || !hasProvider || proofing.status === "loading"}
          action={() =>
            controller.run(() =>
              editor.proofing.run({
                selection: true,
                language: language.trim() || "und",
              }),
            )
          }
        />
        {proofing.status === "loading" && (
          <Command
            label={zh ? "取消" : "Cancel"}
            icon="close"
            action={() => editor.proofing.cancel()}
          />
        )}
        {snapshot.canUndo && proofing.appliedCount > 0 && (
          <Command
            label={zh ? "撤销替换" : "Undo change"}
            icon="undo"
            disabled={disabled}
            action={() => controller.run(() => editor.proofing.undo())}
          />
        )}
      </div>
      {proofing.error && <p role="alert">{proofing.error}</p>}
      {stale && proofing.suggestions.length > 0 && (
        <p role="alert">
          {zh
            ? "文档修订已变化，当前建议已过期，请重新校对。"
            : "Document revision changed. Re-run proofing before applying suggestions."}
        </p>
      )}
      {proofing.protectedFragments.length > 0 && (
        <p role="note">
          {zh
            ? `已跳过 ${proofing.protectedFragments.length} 个受保护控件片段，不会发送或修改受保护内容。`
            : `Skipped ${proofing.protectedFragments.length} protected control fragment(s). Protected content is never sent or modified.`}
        </p>
      )}
      {(proofing.conflictGroups.length > 0 ||
        proofing.droppedDuplicates.length > 0) && (
        <p role="status">
          {zh
            ? `重叠冲突组：${proofing.conflictGroups.length}，已去重：${proofing.droppedDuplicates.length}`
            : `Overlapping conflict groups: ${proofing.conflictGroups.length}, duplicates removed: ${proofing.droppedDuplicates.length}`}
        </p>
      )}
      {visible.length > 0 ? (
        <div
          role="listbox"
          tabIndex={0}
          aria-label={zh ? "校对建议列表" : "Proofing suggestions"}
          aria-activedescendant={
            activeItem ? `proofing-item-${activeItem.id}` : undefined
          }
          onKeyDown={moveFocus}
        >
          {visible.map((item) => {
            const selected = item.id === activeItem?.id;
            return (
              <div
                key={item.id}
                id={`proofing-item-${item.id}`}
                role="option"
                aria-selected={selected}
                onClick={() => editor.proofing.select(item.id)}
              >
                <div>
                  <strong>{item.originalText}</strong>
                  {" → "}
                  <span>{item.replacement}</span>
                  {item.conflictGroup !== null && (
                    <span>
                      {zh
                        ? ` [冲突组 ${item.conflictGroup}]`
                        : ` [Conflict ${item.conflictGroup}]`}
                    </span>
                  )}
                </div>
                {item.message && <p>{item.message}</p>}
                {!item.valid && (
                  <p role="note">
                    {item.reason ||
                      (zh
                        ? "此建议不可应用。"
                        : "Suggestion cannot be applied.")}
                  </p>
                )}
                <div className="flex gap-1">
                  <button
                    type="button"
                    disabled={disabled || !item.valid || stale}
                    onClick={() =>
                      controller.run(() => editor.proofing.apply(item.id))
                    }
                  >
                    {zh ? "应用" : "Apply"}
                  </button>
                  <button
                    type="button"
                    onClick={() => editor.proofing.ignore(item.id)}
                  >
                    {zh ? "忽略" : "Ignore"}
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      ) : (
        proofing.status === "ready" &&
        !proofing.error && (
          <p role="status">
            {proofing.appliedCount > 0
              ? zh
                ? `已应用 ${proofing.appliedCount} 项修订。`
                : `Applied ${proofing.appliedCount} change(s).`
              : zh
                ? "当前选区无待处理校对建议。"
                : "No pending proofing suggestions for this scope."}
          </p>
        )
      )}
    </Group>
  );
}
