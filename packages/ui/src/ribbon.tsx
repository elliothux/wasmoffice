import { useLayoutEffect, useRef, useState, type ReactNode } from "react";
import { Tabs } from "@base-ui/react/tabs";
import { Menu } from "@base-ui/react/menu";
import { ContextMenu } from "@base-ui/react/context-menu";
import {
  ClipboardGroup,
  Command,
  FileMenu,
  Group,
  NativeSlot,
} from "./controls.js";
import { EditorCommandButton, type CommandTarget } from "./commands.js";
import { Icon, type IconName } from "./icons.js";
import { Navigation, Zoom } from "./panels.js";
import type { EditorController } from "./controller.js";
import { messages } from "./messages.js";
import type { EditorHost, PanelProps, RibbonTab } from "./types.js";
import { getPanel } from "./panel-state.js";
import { equalFields, useEditorSlice } from "./use-editor-slice.js";
import { PanelTitleContext } from "./panel-heading.js";
import {
  PluginContextMenuItems,
  PluginRibbonActions,
  PluginRibbonWidgets,
} from "./plugin-host.js";

export interface RibbonAction {
  readonly label: string;
  readonly icon: IconName;
  readonly disabled?: boolean;
  /** True while the action's task panel is open. */
  readonly pressed?: boolean;
  run(): void;
}

export function RibbonMenu({
  actions,
  label,
  group,
  portal,
  className,
  disabled,
  onOpenChange,
  children,
}: {
  actions: readonly RibbonAction[];
  label: string;
  group?: string;
  portal: HTMLElement;
  className: string;
  disabled?: boolean;
  onOpenChange?(open: boolean): void;
  children: ReactNode;
}) {
  return (
    <Menu.Root modal={false} onOpenChange={onOpenChange}>
      <Menu.Trigger
        className={className}
        aria-label={label}
        disabled={disabled ?? false}
      >
        {children}
      </Menu.Trigger>
      <RibbonMenuPopup actions={actions} group={group} portal={portal} />
    </Menu.Root>
  );
}

export const createRibbonMenuHandle = Menu.createHandle;
export const RibbonMenuRoot = Menu.Root;
export const RibbonMenuTrigger = Menu.Trigger;
export const RibbonContextMenuRoot = ContextMenu.Root;
export const RibbonContextMenuTrigger = ContextMenu.Trigger;

export function RibbonContextMenuPopup({
  actions,
  label,
  portal,
  disabled = false,
}: {
  actions: readonly RibbonAction[];
  label: string;
  portal: HTMLElement;
  disabled?: boolean;
}) {
  return (
    <ContextMenu.Portal container={portal}>
      <ContextMenu.Positioner className="wasmoffice-menu-positioner">
        <ContextMenu.Popup className="wasmoffice-menu" aria-label={label}>
          {actions.map((action) => (
            <ContextMenu.Item
              key={action.label}
              disabled={disabled || !!action.disabled}
              onClick={action.run}
            >
              <Icon name={action.icon} />
              {action.label}
            </ContextMenu.Item>
          ))}
        </ContextMenu.Popup>
      </ContextMenu.Positioner>
    </ContextMenu.Portal>
  );
}

export function RibbonMenuPopup({
  actions,
  group,
  portal,
  disabled = false,
}: {
  actions: readonly RibbonAction[];
  group?: string | undefined;
  portal: HTMLElement;
  disabled?: boolean;
}) {
  return (
    <Menu.Portal container={portal}>
      <Menu.Positioner
        className="wasmoffice-menu-positioner"
        sideOffset={4}
        align="start"
      >
        <Menu.Popup className="wasmoffice-menu">
          <Menu.Group>
            {group && (
              <Menu.GroupLabel className="wasmoffice-menu-label">
                {group}
              </Menu.GroupLabel>
            )}
            {actions.map((action) => (
              <Menu.Item
                key={action.label}
                disabled={disabled || !!action.disabled}
                onClick={action.run}
              >
                <Icon name={action.icon} />
                {action.label}
              </Menu.Item>
            ))}
          </Menu.Group>
        </Menu.Popup>
      </Menu.Positioner>
    </Menu.Portal>
  );
}

/** Keep secondary actions reachable without making the tool strip scroll sideways. */
export function RibbonActions({
  actions,
  label,
  more,
  portal,
}: {
  actions: readonly RibbonAction[];
  label: string;
  more: string;
  portal: HTMLElement;
}) {
  if (!actions.length) return null;
  return (
    <>
      <div className="wasmoffice-ribbon-secondary">
        <Group label={label}>
          {actions.map((action) => (
            <Command
              key={action.label}
              label={action.label}
              icon={action.icon}
              disabled={!!action.disabled}
              pressed={action.pressed}
              action={action.run}
            />
          ))}
        </Group>
      </div>
      <div className="wasmoffice-ribbon-more">
        <RibbonMenu
          actions={actions}
          label={more}
          group={label}
          portal={portal}
          className="wasmoffice-command"
        >
          <Icon name="more-horizontal" />
          <span>{more}</span>
          <Icon name="chevron-down" />
        </RibbonMenu>
      </div>
    </>
  );
}

export function EditorRibbon<E extends EditorHost>({
  controller,
  portal,
  editDisabled,
}: {
  controller: EditorController<E>;
  portal: HTMLElement;
  editDisabled: boolean;
}) {
  const [tab, setTab] = useState("edit");
  const [collapsed, setCollapsed] = useState(false);
  const state = controller.getUiSnapshot();
  const panel = getPanel(controller, portal);
  const t = messages(state.locale);
  const { file, document: snapshot } = state;
  const product = controller.product;
  const tabs: readonly RibbonTab[] = product.tabs?.(panel) ?? [
    { id: "edit", label: product.readLabel ? "read" : "edit" },
    { id: "view", label: "view", readOnly: true },
    ...(product.extraTabs
      ? ([
          { id: "pages", label: "pages" },
          { id: "annotations", label: "annotations" },
        ] as const)
      : []),
  ];
  const visible = tabs.filter(
    (entry) => state.mode === "edit" || entry.id === "edit" || entry.readOnly,
  );
  const active =
    visible.find((entry) => entry.id === tab)?.id ?? visible[0]?.id ?? "edit";
  useEditorSlice(
    controller.store,
    "status",
    (status) =>
      active === "view"
        ? [status.page, status.pageCount, status.zoom, status.autoZoom]
        : [],
    equalFields,
  );
  return (
    <Tabs.Root
      value={active}
      onValueChange={(value) => {
        if (typeof value === "string") setTab(value);
      }}
    >
      <div className="wasmoffice-tabs">
        <FileMenu
          key={snapshot?.documentId}
          controller={controller}
          state={state}
          portal={portal}
          actions={panel && product.fileActions?.(panel)}
        />
        <Tabs.List className="wasmoffice-tab-list" aria-label={t.edit}>
          {visible.map(({ id, label, contextual }) => (
            <Tabs.Tab
              key={id}
              value={id}
              className={contextual ? "wasmoffice-tab-contextual" : undefined}
            >
              {t[label]}
            </Tabs.Tab>
          ))}
        </Tabs.List>
        <button
          type="button"
          className="wasmoffice-collapse"
          aria-label={collapsed ? t.expand : t.collapse}
          aria-expanded={!collapsed}
          onClick={() => setCollapsed(!collapsed)}
        >
          <Icon name={collapsed ? "chevron-down" : "chevron-up"} />
        </button>
      </div>
      {!collapsed && visible.length > 0 && file && panel && (
        <Tabs.Panel
          key={active}
          value={active}
          data-format={product.format}
          data-tab={active}
          className={
            product.tabs
              ? "wasmoffice-ribbon wasmoffice-ribbon-compact"
              : "wasmoffice-ribbon"
          }
        >
          {active === "edit" && (
            <>
              <ClipboardGroup
                key={snapshot?.documentId}
                controller={controller}
                state={state}
                file={file}
                portal={portal}
                disabled={panel.disabled || !!snapshot?.recoveryNeeded}
              />
              {state.mode === "edit" && !product.tabs && (
                <Group label={t.history}>
                  <EditorCommandButton id="undo" />
                  <EditorCommandButton id="redo" />
                </Group>
              )}
            </>
          )}
          {active === "view" && (
            <>
              {product.render("navigation", panel) ?? <Navigation {...panel} />}
              <Group label={t.zoom}>
                <Zoom {...panel} />
              </Group>
            </>
          )}
          {(active !== "edit" || state.mode === "edit" || !!product.tabs) &&
            product.render(active, {
              ...panel,
              disabled:
                active === "view"
                  ? panel.disabled
                  : active === "edit" && !product.editReadOnly
                    ? panel.disabled || !!snapshot?.recoveryNeeded
                    : editDisabled,
            })}
          {active === "edit" && (
            <>
              <PluginRibbonActions
                controller={controller}
                disabled={
                  panel.disabled ||
                  state.mode === "view" ||
                  !!snapshot?.recoveryNeeded
                }
              />
              <PluginRibbonWidgets
                controller={controller}
                portal={portal}
                disabled={
                  panel.disabled ||
                  state.mode === "view" ||
                  !!snapshot?.recoveryNeeded
                }
              />
            </>
          )}
          {active === "view" && (
            <Group label={t.refresh}>
              <Command
                label={snapshot?.recoveryNeeded ? t.recover : t.refresh}
                icon="refresh"
                disabled={panel.disabled}
                action={() => controller.run(() => file.recover())}
              />
            </Group>
          )}
        </Tabs.Panel>
      )}
    </Tabs.Root>
  );
}

function plainPrimaryButton(event: MouseEvent): boolean {
  return (
    event.button === 0 &&
    !event.altKey &&
    !event.ctrlKey &&
    !event.metaKey &&
    !event.shiftKey
  );
}

export function EditorSurface<E extends EditorHost>({
  controller,
  panel,
  portal,
}: {
  controller: EditorController<E>;
  panel?: PanelProps<E> | undefined;
  portal: HTMLElement;
}) {
  const target = useRef<CommandTarget | undefined>(undefined);
  const press =
    useRef<Pick<PointerEvent, "target" | "pointerId" | "clientX" | "clientY">>(
      undefined,
    );
  const clickTarget = useRef<EventTarget | null>(null);
  const returnFocus = useRef<HTMLElement | null>(null);
  const focusPanel = useRef(false);
  const menuOpen = useRef(false);
  const [isMenuOpen, setMenuOpen] = useState(false);
  const [menuObject, setMenuObject] = useState<EventTarget | null>(null);
  const pendingMenu = useRef<AbortController | undefined>(undefined);
  useEditorSlice(controller.store, "document", ({ document }) =>
    isMenuOpen ? document : undefined,
  );
  const currentPanel = () => getPanel(controller, portal);
  useLayoutEffect(() => () => pendingMenu.current?.abort(), []);
  const node = (
    <NativeSlot node={controller.surfaces} className="wasmoffice-surfaces" />
  );
  if (!controller.product.contextActions) return node;
  const menuPanel = isMenuOpen ? currentPanel() : undefined;
  const objectAction =
    menuPanel && controller.product.objectAction?.(menuPanel, menuObject);
  const objectExtra =
    objectAction && menuPanel
      ? controller.product.objectContextActions?.(menuPanel, menuObject)
      : undefined;
  const actions = objectAction
    ? [objectAction, ...(objectExtra ?? [])]
    : menuPanel
      ? controller.product.contextActions(menuPanel)
      : [];
  const t = messages(panel?.state.locale ?? "en-US");
  const commands = controller.commands;
  const snapshot = menuPanel?.state.document;
  const checkPointerPosition = (event: PointerEvent) => {
    const start = press.current;
    if (
      start?.pointerId === event.pointerId &&
      (start.clientX !== event.clientX || start.clientY !== event.clientY)
    )
      press.current = undefined;
  };
  const { objectAction: doubleClickAction, objectClickAction } =
    controller.product;
  const pointerAction = (
    event: MouseEvent,
    actionFor: typeof objectClickAction,
  ) => {
    const panel = currentPanel();
    const action =
      panel && actionFor?.call(controller.product, panel, event.target, event);
    if (!action || action.disabled) return;
    event.preventDefault();
    action.run();
  };
  return (
    <ContextMenu.Root
      onOpenChange={(open) => {
        menuOpen.current = open;
        setMenuOpen(open);
        if (open) {
          focusPanel.current = false;
          target.current = commands.captureTarget();
        } else setMenuObject(null);
      }}
    >
      <ContextMenu.Trigger
        className="wasmoffice-context-surface"
        onPointerDownCapture={
          objectClickAction &&
          ((event) => {
            const { target, pointerId, clientX, clientY } = event.nativeEvent;
            press.current =
              event.isPrimary && plainPrimaryButton(event.nativeEvent)
                ? { target, pointerId, clientX, clientY }
                : undefined;
          })
        }
        onPointerMoveCapture={
          objectClickAction &&
          ((event) => checkPointerPosition(event.nativeEvent))
        }
        onPointerUpCapture={
          objectClickAction &&
          ((event) => checkPointerPosition(event.nativeEvent))
        }
        onPointerCancelCapture={
          objectClickAction &&
          (() => {
            press.current = undefined;
          })
        }
        onClick={(event) => {
          if (!objectClickAction) return;
          const start = press.current;
          press.current = undefined;
          const native = event.nativeEvent;
          const valid =
            start?.target === native.target && plainPrimaryButton(native);
          if (
            valid &&
            event.detail === 2 &&
            clickTarget.current === native.target
          )
            return;
          clickTarget.current =
            valid && event.detail === 1 ? native.target : null;
          if (valid && event.detail > 0)
            pointerAction(native, objectClickAction);
        }}
        onDoubleClick={(event) => {
          const original = clickTarget.current;
          clickTarget.current = null;
          if (
            !objectClickAction ||
            (original === event.nativeEvent.target &&
              plainPrimaryButton(event.nativeEvent))
          )
            pointerAction(event.nativeEvent, doubleClickAction);
        }}
        onKeyDownCapture={(event) => {
          const panel = currentPanel();
          if (
            event.key !== "Escape" ||
            event.defaultPrevented ||
            event.nativeEvent.isComposing ||
            menuOpen.current ||
            pendingMenu.current ||
            !panel ||
            !controller.product.objectEscape
          )
            return;
          const current = controller.getUiSnapshot();
          if (
            current.file !== panel.file ||
            current.document?.composition ||
            current.document?.draft ||
            current.document?.dragging
          )
            return;
          // The native worksheet viewport consumes Escape on bubble.
          if (controller.product.objectEscape(panel, event.target)) {
            event.preventDefault();
            event.stopPropagation();
          }
        }}
        onContextMenuCapture={(event) => {
          pendingMenu.current?.abort();
          const { file, loading } = controller.getUiSnapshot();
          const native = event.nativeEvent;
          const trigger = event.currentTarget;
          if (!file || loading || native.target === trigger) return;
          if (controller.product.objectAction) setMenuObject(native.target);
          const pending = new AbortController();
          const preparation = file.editor.prepareContextMenu?.(
            native,
            pending.signal,
          );
          if (!preparation) return;
          event.preventDefault();
          event.stopPropagation();
          pendingMenu.current = pending;
          const options = { capture: true, signal: pending.signal };
          const document = trigger.ownerDocument;
          document.addEventListener(
            "pointerdown",
            () => pending.abort(),
            options,
          );
          document.addEventListener(
            "click",
            (click) => {
              if (click.button === 0) pending.abort();
            },
            options,
          );
          document.addEventListener(
            "keydown",
            (key) => {
              if (key.key === "Escape") pending.abort();
            },
            options,
          );
          const isCurrent = () => {
            const current = controller.getUiSnapshot();
            return (
              trigger.isConnected &&
              file.surface.isConnected &&
              current.file === file &&
              !current.loading &&
              !current.document?.closed &&
              !current.document?.paused &&
              !current.document?.recoveryNeeded
            );
          };
          const unsubscribe = controller.subscribe(() => {
            if (!isCurrent()) pending.abort();
          });
          pending.signal.addEventListener("abort", unsubscribe, { once: true });
          controller.run(async () => {
            try {
              await preparation;
              if (pending.signal.aborted || !isCurrent()) return;
              trigger.dispatchEvent(new MouseEvent("contextmenu", native));
            } catch (error) {
              if (!pending.signal.aborted && isCurrent()) throw error;
            } finally {
              pending.abort();
              if (pendingMenu.current === pending)
                pendingMenu.current = undefined;
            }
          });
        }}
        onContextMenu={(event) => {
          const root = event.currentTarget.getRootNode();
          const active =
            root instanceof ShadowRoot
              ? root.activeElement
              : document.activeElement;
          returnFocus.current =
            active instanceof HTMLElement &&
            event.currentTarget.contains(active)
              ? active
              : null;
        }}
        onKeyDown={(event) => {
          if (
            event.key !== "ContextMenu" &&
            !(event.shiftKey && event.key === "F10")
          )
            return;
          if (
            event.nativeEvent.isComposing ||
            controller.getUiSnapshot().document?.composition
          )
            return;
          pendingMenu.current?.abort();
          event.preventDefault();
          const anchor =
            event.target instanceof Element
              ? event.target
              : event.currentTarget;
          const rect = anchor.getBoundingClientRect();
          (controller.product.objectAction
            ? anchor
            : event.currentTarget
          ).dispatchEvent(
            new MouseEvent("contextmenu", {
              bubbles: true,
              cancelable: true,
              composed: true,
              clientX: rect.left,
              clientY: rect.bottom,
            }),
          );
        }}
      >
        {node}
      </ContextMenu.Trigger>
      <ContextMenu.Portal container={portal}>
        <ContextMenu.Positioner className="wasmoffice-menu-positioner">
          <ContextMenu.Popup
            className="wasmoffice-menu"
            aria-label={t.contextActions}
            finalFocus={() => {
              if (focusPanel.current) {
                const panel = controller.surfaces
                  .closest(".wasmoffice-workbench")
                  ?.querySelector<HTMLElement>(".wasmoffice-task-panel");
                // The user can already be editing a field while the menu closes.
                if (!panel?.matches(":focus-within"))
                  panel
                    ?.querySelector<HTMLElement>(".wasmoffice-task-header")
                    ?.focus({ preventScroll: true });
                return false;
              }
              return returnFocus.current ?? true;
            }}
          >
            {[
              "copy",
              ...(panel?.state.mode === "edit" ? ["undo", "redo"] : []),
            ].map((id) => {
              const state = commands.getSnapshot(id);
              if (!state) return null;
              return (
                <ContextMenu.Item
                  key={id}
                  disabled={!state.enabled || !!snapshot?.busy}
                  onClick={() =>
                    void commands.execute(id, target.current).catch(() => {})
                  }
                >
                  {state.icon && <Icon name={state.icon} />}
                  {state.label}
                </ContextMenu.Item>
              );
            })}
            {actions.map((action) => (
              <ContextMenu.Item
                key={action.label}
                disabled={!!action.disabled}
                onClick={() => {
                  focusPanel.current = action === objectAction;
                  action.run();
                }}
              >
                <Icon name={action.icon} />
                {action.label}
              </ContextMenu.Item>
            ))}
            <PluginContextMenuItems
              controller={controller}
              disabled={!!menuPanel?.disabled || !!snapshot?.busy}
              target={target.current}
            />
          </ContextMenu.Popup>
        </ContextMenu.Positioner>
      </ContextMenu.Portal>
    </ContextMenu.Root>
  );
}

export interface EditorPanelProps {
  label: string;
  /** Header icon; use the icon of the command that opens the panel. */
  icon?: IconName | undefined;
  closeLabel: string;
  closeDisabled?: boolean;
  close(): void;
  children: ReactNode;
}

export function EditorPanel({
  label,
  icon,
  closeLabel,
  closeDisabled,
  close,
  children,
}: EditorPanelProps) {
  const header = useRef<HTMLElement>(null);
  useLayoutEffect(() => {
    header.current?.focus({ preventScroll: true });
  }, []);
  return (
    <aside
      className="wasmoffice-properties wasmoffice-task-panel"
      aria-label={label}
      onKeyDown={(event) => {
        if (
          event.key === "Escape" &&
          !event.defaultPrevented &&
          !(
            event.target instanceof Element &&
            event.target.matches(":is(select:open, input:open)")
          ) &&
          !event.nativeEvent.isComposing &&
          event.nativeEvent.keyCode !== 229 &&
          !closeDisabled
        ) {
          event.stopPropagation();
          close();
        }
      }}
    >
      <header className="wasmoffice-task-header" tabIndex={-1} ref={header}>
        {icon && (
          <span className="wasmoffice-task-icon" aria-hidden="true">
            <Icon name={icon} />
          </span>
        )}
        <strong>{label}</strong>
        <button
          type="button"
          aria-label={closeLabel}
          disabled={closeDisabled}
          onClick={close}
        >
          <Icon name="close" />
        </button>
      </header>
      <div className="wasmoffice-task-body">
        <PanelTitleContext.Provider value={label}>
          {children}
        </PanelTitleContext.Provider>
      </div>
    </aside>
  );
}
