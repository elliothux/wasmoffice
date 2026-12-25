import { Component, useEffect, useRef, useState, type ReactNode } from "react";
import { ContextMenu } from "@base-ui/react/context-menu";
import type { CommandTarget } from "@wasmoffice/web-core/editor-commands";
import type { PluginMenuItem } from "@wasmoffice/web-core/plugins";
import { useEditorCommand } from "./commands.js";
import type { EditorController } from "./controller.js";
import { Group } from "./controls.js";
import type { InspectorTask } from "./editor-slices.js";
import { Icon } from "./icons.js";
import { messages } from "./messages.js";
import type {
  ReactPluginOverlayContext,
  ReactPluginPanelContext,
  ReactPluginWidgetContext,
} from "./plugin-react.js";
import {
  OVERLAY_LAYER_STYLE,
  getOrCreateRuntime,
  resolvePanelEntry,
  resolvePluginIcon,
  runtimesByOptions,
  usePluginSnapshot,
} from "./plugin-runtime.js";
import { EditorPanel } from "./ribbon.js";
import type { EditorHost } from "./types.js";

export {
  dispatchPluginShortcut,
  runUiBeforeSave,
  syncPluginConfigLink,
  useHasMatchingPluginPanel,
} from "./plugin-runtime.js";

class PluginRenderBoundary extends Component<
  { readonly onError: (error: unknown) => void; readonly children: ReactNode },
  { readonly failed: boolean }
> {
  override state = { failed: false };
  static getDerivedStateFromError(): { failed: boolean } {
    return { failed: true };
  }
  override componentDidCatch(error: unknown): void {
    this.props.onError(error);
  }
  override render(): ReactNode {
    return this.state.failed ? null : this.props.children;
  }
}

/** Binds the instance-scoped `PluginHost`, DOM overlay container, and lifecycle teardown. */
export function PluginLifecycleBridge<E extends EditorHost>({
  controller,
}: {
  controller: EditorController<E>;
}) {
  const overlayRef = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const runtime = getOrCreateRuntime(controller);
    runtimesByOptions.set(controller.options, runtime);
    runtime.activate(overlayRef.current);
    const unsubscribe = controller.subscribe(() => {
      runtimesByOptions.set(controller.options, runtime);
      runtime.refresh();
    });
    runtime.refresh();
    return () => {
      unsubscribe();
      runtime.deactivate();
    };
  }, [controller]);
  return (
    <div
      ref={overlayRef}
      className="wasmoffice-plugin-overlays"
      data-wasmoffice-plugin-overlays=""
      style={OVERLAY_LAYER_STYLE}
    />
  );
}

/** Renders `react.canvasOverlay` layers inside the ShadowRoot workspace. */
export function PluginCanvasOverlay<E extends EditorHost>({
  controller,
  portal,
}: {
  controller: EditorController<E>;
  portal: HTMLElement;
}) {
  const snapshot = usePluginSnapshot(controller);
  const runtime = getOrCreateRuntime(controller);
  const [container, setContainer] = useState<HTMLDivElement | null>(null);
  if (snapshot.canvasOverlays.length === 0 || !snapshot.file) return null;
  return (
    <div
      ref={setContainer}
      className="wasmoffice-plugin-canvas-overlay"
      data-wasmoffice-plugin-canvas-overlay=""
      style={OVERLAY_LAYER_STYLE}
    >
      {container &&
        snapshot.canvasOverlays.map((entry) => {
          const ctx: ReactPluginOverlayContext = Object.freeze({
            ...entry.webCtx,
            portal,
            container,
          });
          return (
            <PluginRenderBoundary
              key={`${snapshot.version}:${entry.pluginId}`}
              onError={(error) =>
                runtime.reportHookError(entry.pluginId, "renderOverlay", error)
              }
            >
              {entry.render(ctx)}
            </PluginRenderBoundary>
          );
        })}
    </div>
  );
}

/** Renders an active `react.panels` entry wrapped inside `EditorPanel`. */
export function PluginTaskPanel<E extends EditorHost>({
  controller,
  portal,
  task,
}: {
  controller: EditorController<E>;
  portal: HTMLElement;
  task: InspectorTask;
}) {
  const snapshot = usePluginSnapshot(controller);
  const runtime = getOrCreateRuntime(controller);
  const entry = resolvePanelEntry(snapshot, task.id);
  const { file, signal } = snapshot;
  if (!entry || !file || !signal) return null;
  const focusEditor = () => {
    if (controller.getUiSnapshot().file === file) file.editor.focus();
  };
  const close = () => {
    controller.showTask(undefined);
    focusEditor();
  };
  const ctx: ReactPluginPanelContext = Object.freeze({
    ...entry.webCtx,
    portal,
    signal,
    close,
    focusEditor,
  });
  return (
    <EditorPanel
      label={entry.def.title}
      icon={resolvePluginIcon(entry.def.icon)}
      closeLabel={messages(controller.getUiSnapshot().locale).close}
      close={close}
    >
      <PluginRenderBoundary
        key={`${snapshot.version}:${entry.pluginId}:${entry.def.id}`}
        onError={(error) =>
          runtime.reportHookError(entry.pluginId, "renderPanel", error)
        }
      >
        {entry.def.render(ctx)}
      </PluginRenderBoundary>
    </EditorPanel>
  );
}

function PluginRibbonButton<E extends EditorHost>({
  controller,
  item,
  disabled,
}: {
  controller: EditorController<E>;
  item: PluginMenuItem;
  disabled: boolean;
}) {
  const cmd = useEditorCommand(item.commandId, controller.commands);
  const isDisabled = disabled || !cmd?.enabled;
  const icon = resolvePluginIcon(item.icon ?? cmd?.icon);
  return (
    <button
      type="button"
      className="wasmoffice-command"
      data-plugin-menu-item={item.id}
      title={cmd?.disabledReason ?? item.label}
      aria-description={cmd?.disabledReason}
      aria-pressed={cmd?.pressed}
      disabled={isDisabled}
      onClick={() => {
        if (!isDisabled)
          void controller.commands.execute(item.commandId).catch(() => {});
      }}
    >
      {icon && <Icon name={icon} />}
      <span>{item.label}</span>
    </button>
  );
}

/** Renders `menus.ribbon` command items grouped in the editor ribbon. */
export function PluginRibbonActions<E extends EditorHost>({
  controller,
  disabled,
}: {
  controller: EditorController<E>;
  disabled: boolean;
}) {
  const snapshot = usePluginSnapshot(controller);
  if (snapshot.ribbonMenus.length === 0) return null;
  const groups = new Map<string, PluginMenuItem[]>();
  for (const item of snapshot.ribbonMenus) {
    const label = item.group ?? "";
    const list = groups.get(label) ?? [];
    list.push(item);
    groups.set(label, list);
  }
  const fallback = messages(controller.getUiSnapshot().locale).contextActions;
  return (
    <>
      {[...groups.entries()].map(([group, items]) => (
        <Group key={group || "__plugins__"} label={group || fallback}>
          {items.map((item) => (
            <PluginRibbonButton
              key={item.id}
              controller={controller}
              item={item}
              disabled={disabled}
            />
          ))}
        </Group>
      ))}
    </>
  );
}

/** Renders `react.ribbonWidgets` entries inside the editor ribbon. */
export function PluginRibbonWidgets<E extends EditorHost>({
  controller,
  portal,
  disabled,
}: {
  controller: EditorController<E>;
  portal: HTMLElement;
  disabled: boolean;
}) {
  const snapshot = usePluginSnapshot(controller);
  const runtime = getOrCreateRuntime(controller);
  const file = snapshot.file;
  if (snapshot.widgets.length === 0 || !file) return null;
  const focusEditor = () => {
    if (controller.getUiSnapshot().file === file) file.editor.focus();
  };
  return (
    <>
      {snapshot.widgets.map((entry) => {
        const ctx: ReactPluginWidgetContext = Object.freeze({
          ...entry.webCtx,
          portal,
          disabled,
          showTask: (task?: string) => controller.showTask(task),
          focusEditor,
        });
        return (
          <div
            key={entry.id}
            className="wasmoffice-group"
            role="group"
            aria-label={entry.id}
            data-plugin-widget={entry.id}
          >
            <PluginRenderBoundary
              key={`${snapshot.version}:${entry.pluginId}:${entry.id}`}
              onError={(error) =>
                runtime.reportHookError(entry.pluginId, "renderWidget", error)
              }
            >
              {entry.render(ctx)}
            </PluginRenderBoundary>
          </div>
        );
      })}
    </>
  );
}

function PluginContextMenuItem<E extends EditorHost>({
  controller,
  item,
  disabled,
  target,
}: {
  controller: EditorController<E>;
  item: PluginMenuItem;
  disabled: boolean;
  target: CommandTarget | undefined;
}) {
  const cmd = useEditorCommand(item.commandId, controller.commands);
  const isDisabled = disabled || !cmd?.enabled;
  const icon = resolvePluginIcon(item.icon ?? cmd?.icon);
  return (
    <ContextMenu.Item
      disabled={isDisabled}
      onClick={() => {
        if (!isDisabled)
          void controller.commands
            .execute(item.commandId, target)
            .catch(() => {});
      }}
    >
      {icon && <Icon name={icon} />}
      {item.label}
    </ContextMenu.Item>
  );
}

/** Renders `menus.contextMenu` command items inside the surface context menu. */
export function PluginContextMenuItems<E extends EditorHost>({
  controller,
  disabled,
  target,
}: {
  controller: EditorController<E>;
  disabled: boolean;
  target: CommandTarget | undefined;
}) {
  const snapshot = usePluginSnapshot(controller);
  if (snapshot.contextMenus.length === 0) return null;
  return (
    <>
      {snapshot.contextMenus.map((item) => (
        <PluginContextMenuItem
          key={item.id}
          controller={controller}
          item={item}
          disabled={disabled}
          target={target}
        />
      ))}
    </>
  );
}
