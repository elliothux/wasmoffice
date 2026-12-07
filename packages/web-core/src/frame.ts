import { DocumentError } from "@open-document/wasm/abi/session";
import { errorResponse } from "./protocol.js";

export type FrameRequest<Command, View> = {
  operation: "dispatchFrame";
  command: Command;
  present: View;
};

type FrameError = {
  message: string;
  code?: string;
  part?: string;
  offset?: number;
};

export class ViewFailure extends DocumentError {
  constructor(error: unknown) {
    const { error: message, code, part, offset } = errorResponse(0, error);
    super(code ?? "view-degraded", message, part ?? "", offset ?? -1);
  }
}

export function needsEditorRecovery(error: unknown): boolean {
  return (
    error instanceof DocumentError &&
    !(error instanceof ViewFailure) &&
    ["worker", "stale-revision", "revision-conflict"].includes(error.code)
  );
}

export type FramePresentation<Scene> =
  { ok: true; scene: Scene } | { ok: false; error: FrameError };

export interface FrameCommit<State, Scene> {
  state: State;
  presentation: FramePresentation<Scene>;
}

/** An edit can commit before rendering fails. Keep its revision available. */
export async function completeFrame<State, Scene>(
  state: State,
  present: (state: State) => Scene | Promise<Scene>,
): Promise<FrameCommit<State, Scene>> {
  try {
    return { state, presentation: { ok: true, scene: await present(state) } };
  } catch (cause) {
    const { error: message, code, part, offset } = errorResponse(0, cause);
    return {
      state,
      presentation: {
        ok: false,
        error: {
          message,
          ...(code === undefined ? {} : { code }),
          ...(part === undefined ? {} : { part }),
          ...(offset === undefined ? {} : { offset }),
        },
      },
    };
  }
}

export function frameScene<Scene>(
  presentation: FramePresentation<Scene>,
): Scene {
  if (presentation.ok) return presentation.scene;
  const { message, code, part, offset } = presentation.error;
  throw new ViewFailure(
    new DocumentError(
      code ?? "view-degraded",
      message,
      part ?? "",
      offset ?? -1,
    ),
  );
}
