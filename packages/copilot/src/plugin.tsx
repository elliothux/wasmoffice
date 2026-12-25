import { useEffect, useRef, useState } from "react";
import type {
  ReactEditorPlugin,
  ReactPluginPanelContext,
  ReactPluginWidgetContext,
} from "@wasmoffice/ui/plugin-react";
import type {
  PluginFormat,
  PluginSelectionEvent,
} from "@wasmoffice/web-core/plugins";
import { CopilotPanel } from "./CopilotPanel.js";
import {
  CopilotController,
  type CopilotControllerOptions,
} from "./controller.js";

export const COPILOT_PANEL_ID = "copilot";
export const COPILOT_PLUGIN_ID = "wasmoffice.copilot";

export interface CopilotPluginOptions extends CopilotControllerOptions {
  readonly id?: string | undefined;
  readonly title?: string | undefined;
  readonly buttonLabel?: string | undefined;
  readonly formats?: readonly PluginFormat[] | undefined;
  readonly onController?: ((controller: CopilotController) => void) | undefined;
}

const DEFAULT_FORMATS: readonly PluginFormat[] = Object.freeze([
  "docx",
  "xlsx",
  "pptx",
  "pdf",
]);

function MountedCopilotPanel({
  ctx,
  options,
  onMount,
}: {
  readonly ctx: ReactPluginPanelContext;
  readonly options: CopilotPluginOptions;
  readonly onMount: (controller: CopilotController) => () => void;
}) {
  const [controller] = useState(() => new CopilotController(ctx, options));
  const onControllerRef = useRef(options.onController);
  onControllerRef.current = options.onController;

  useEffect(() => {
    const detach = onMount(controller);
    onControllerRef.current?.(controller);
    const onAbort = () => controller.abortActive("Panel closed");
    ctx.signal.addEventListener("abort", onAbort);
    return () => {
      ctx.signal.removeEventListener("abort", onAbort);
      detach();
      controller.dispose();
    };
  }, [controller, ctx.signal, onMount]);

  return (
    <CopilotPanel
      controller={controller}
      onClose={() => ctx.close()}
      onFocusEditor={() => ctx.focusEditor()}
    />
  );
}

/**
 * Creates a decoupled Layer-3 React editor plugin providing the GenOffice-style
 * Copilot sidebar, selection quick actions, slash commands, inline suggestions,
 * and review-gated edits using only public SDK APIs.
 */
export function createCopilotPlugin(
  options: CopilotPluginOptions = {},
): ReactEditorPlugin {
  const id = options.id ?? COPILOT_PLUGIN_ID;
  const title = options.title ?? "Copilot";
  const buttonLabel = options.buttonLabel ?? "Copilot";
  const formats = options.formats ?? DEFAULT_FORMATS;
  let activeController: CopilotController | undefined;

  const handleMount = (controller: CopilotController) => {
    activeController = controller;
    return () => {
      if (activeController === controller) {
        activeController = undefined;
      }
    };
  };

  return {
    id,
    apiVersion: 1,
    formats,
    capabilities: ["query", "reveal", "selection", "panels", "ribbonWidgets"],
    onSelectionChange(_ctx, selection: PluginSelectionEvent) {
      activeController?.onSelectionEvent(selection);
    },
    react: {
      ribbonWidgets: {
        [COPILOT_PANEL_ID]: (ctx: ReactPluginWidgetContext) => (
          <button
            type="button"
            className="wasmoffice-command"
            data-copilot-open="true"
            disabled={ctx.disabled}
            onClick={() => ctx.showTask(COPILOT_PANEL_ID)}
          >
            {buttonLabel}
          </button>
        ),
      },
      panels: [
        {
          id: COPILOT_PANEL_ID,
          title,
          icon: "sparkles",
          render: (ctx: ReactPluginPanelContext) => (
            <MountedCopilotPanel
              ctx={ctx}
              options={options}
              onMount={handleMount}
            />
          ),
        },
      ],
    },
  };
}
