import type { UiSnapshot } from "./controller.js";
import type { EditorHost, PanelProps } from "./types.js";
export type { PanelProps } from "./types.js";
import { Command, Group } from "./controls.js";
import { messages } from "./messages.js";
export function Navigation<E extends EditorHost>({
  controller,
  state,
  file,
  disabled,
}: PanelProps<E>) {
  const t = messages(state.locale);
  const snapshot = file.editor.getSnapshot();
  const page = snapshot.page,
    count = snapshot.pageCount;
  const navigate = (index: number) =>
    controller.run(() => {
      return file.navigate(index);
    });
  return (
    <Group label={t.navigation}>
      <Command
        label={t.previous}
        icon="chevron-left"
        disabled={disabled || page <= 0}
        action={() => navigate(page - 1)}
      />
      <span className="wasmoffice-page-count">
        {page + 1} / {count}
      </span>
      <Command
        label={t.next}
        icon="chevron-right"
        disabled={disabled || page + 1 >= count}
        action={() => navigate(page + 1)}
      />
    </Group>
  );
}

export function Zoom<E extends EditorHost>({
  controller,
  state,
  file,
  disabled,
}: PanelProps<E>) {
  const t = messages(state.locale);
  const current = state.document?.zoom ?? 1;
  const autoZoom = !!file.editor.fitToView && state.document?.autoZoom;
  const fitLabel = file.format === "pptx" ? t.fitSlide : t.fitPageWidth;
  const percent = Math.round(current * 100) + "%";
  const presets = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 4];
  return (
    <label className="wasmoffice-zoom">
      <span className="wasmoffice-sr-only">{t.zoom}</span>
      <select
        aria-label={t.zoom}
        disabled={disabled}
        value={autoZoom ? "fit" : current}
        onChange={(event) => {
          const value = event.currentTarget.value;
          controller.run(() =>
            value === "fit" && file.editor.fitToView
              ? file.editor.fitToView()
              : file.editor.setZoom(Number(value)),
          );
        }}
      >
        {file.editor.fitToView && (
          <option value="fit">
            {autoZoom ? percent + " · " + fitLabel : fitLabel}
          </option>
        )}
        {!autoZoom && !presets.includes(current) && (
          <option value={current}>{percent}</option>
        )}
        {presets.map((zoom) => (
          <option key={zoom} value={zoom}>
            {Math.round(zoom * 100)}%
          </option>
        ))}
      </select>
    </label>
  );
}

export function Details({
  state,
  localize,
}: {
  state: UiSnapshot;
  localize?: (reason: string) => string;
}) {
  const t = messages(state.locale),
    snapshot = state.document;
  const reasons = [
    snapshot?.readOnlyReason ?? "",
    ...(snapshot?.diagnostics ?? []),
  ].filter(Boolean);
  return reasons.length ? (
    <details>
      <summary>
        {t.diagnostics} ({reasons.length})
      </summary>
      <ul>
        {reasons.map((reason, index) => (
          <li key={index}>{localize?.(reason) ?? reason}</li>
        ))}
      </ul>
    </details>
  ) : null;
}
