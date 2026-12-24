import type { ReactNode } from "react";
import {
  WEB_HOST_PLUGIN_CAPABILITIES,
  type PluginErrorHandler,
  type PluginHost,
  type WebHostPlugin,
  type WebPluginContext,
} from "@wasmoffice/web-core/plugins";

export const REACT_PLUGIN_CAPABILITIES = Object.freeze([
  ...WEB_HOST_PLUGIN_CAPABILITIES,
  "panels",
  "ribbonWidgets",
  "canvasOverlay",
] as const);

export type ReactPluginCapability = (typeof REACT_PLUGIN_CAPABILITIES)[number];

export interface ReactPluginPanelContext extends WebPluginContext {
  readonly portal: HTMLElement;
  readonly signal: AbortSignal;
  readonly close: () => void;
  readonly focusEditor: () => void;
}

export interface ReactPluginWidgetContext extends WebPluginContext {
  readonly portal: HTMLElement;
  readonly disabled: boolean;
  readonly showTask: (task?: string) => void;
  readonly focusEditor: () => void;
}

export interface ReactPluginOverlayContext extends WebPluginContext {
  readonly portal: HTMLElement;
  readonly container: HTMLElement;
}

export interface ReactPluginPanelDef {
  readonly id: string;
  readonly title: string;
  readonly icon?: string | undefined;
  readonly render: (ctx: ReactPluginPanelContext) => ReactNode;
}

export interface ReactEditorPluginAdditions {
  readonly panels?: readonly ReactPluginPanelDef[] | undefined;
  readonly ribbonWidgets?:
    | Readonly<Record<string, (ctx: ReactPluginWidgetContext) => ReactNode>>
    | undefined;
  readonly canvasOverlay?:
    ((ctx: ReactPluginOverlayContext) => ReactNode) | undefined;
}

/** Concentric Layer-3 plugin contract (`CorePlugin ⊂ WebHostPlugin ⊂ ReactEditorPlugin`). */
export interface ReactEditorPlugin<
  Cmd = Record<string, unknown>,
> extends WebHostPlugin<Cmd> {
  readonly react?: ReactEditorPluginAdditions | undefined;
}

export type { PluginErrorHandler, PluginHost };
