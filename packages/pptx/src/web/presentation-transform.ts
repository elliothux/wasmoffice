import type { PptxQuery, PptxSelection } from "../core/pptx.js";
import type { PptxClient } from "./pptx.js";
import {
  PresentationInputError,
  rejectedTransformError,
} from "./presentation-input-error.js";
import {
  assertPresentationSelection,
  samePresentationSelection,
} from "./presentation-selection.js";

export type FrameAxis = "x" | "y" | "width" | "height";

type TransformFrame = NonNullable<PptxQuery["transformFrame"]>;

export function frameSizeBounds(
  frame: TransformFrame,
  axis: "width" | "height",
  multiple: boolean,
  lockAspect: boolean,
) {
  const minimum = frame.line || multiple ? 0 : 0.1;
  const maximum = 14400;
  if (!lockAspect) return { min: minimum, max: maximum };
  const other = axis === "width" ? frame.height : frame.width;
  const ratio = frame[axis] / other;
  return {
    min: Math.max(minimum, minimum * ratio),
    max: Math.min(maximum, maximum * ratio),
  };
}

type PresentationTransform =
  | { dx: number; dy: number; handle: number }
  | {
      axis: FrameAxis;
      value: number;
      selection: PptxSelection;
      lockAspect: boolean;
    };

async function transformPresentationSelection(
  client: PptxClient,
  state: PptxQuery,
  profile: Record<string, string>,
  change: PresentationTransform,
): Promise<PptxQuery> {
  const { revision } = state;
  let candidateId: number;
  if ("axis" in change) {
    const frame = state.transformFrame;
    if (!frame || !samePresentationSelection(change.selection, state.selection))
      throw new PresentationInputError("The selected objects have changed");
    const { axis, value } = change;
    const size = axis === "width" || axis === "height";
    const locked = size && change.lockAspect;
    if (locked) {
      if (
        state.selection.objects.length !== 1 ||
        frame.line ||
        frame.width <= 0 ||
        frame.height <= 0
      )
        throw new PresentationInputError("Invalid PPTX object size");
      const { min, max } = frameSizeBounds(frame, axis, false, true);
      if (!Number.isFinite(value) || value < min || value > max)
        throw new PresentationInputError("Invalid PPTX object size");
    }
    if (frame[axis] === value) return state;
    const { x, y, width, height } = frame;
    candidateId = await client.execute({
      operation: "beginPptx",
      revision,
      kind: "transform",
      candidateOnly: true,
    });
    await client.execute({
      operation: "transformPptx",
      revision,
      candidateId,
      slidePosition: true,
      x,
      y,
      width: locked && axis === "height" ? (value * width) / height : width,
      height: locked && axis === "width" ? (value * height) / width : height,
      [axis]: value,
    });
  } else {
    candidateId = await client.execute({
      operation: "dragPptx",
      revision,
      kind: "transform",
      candidateOnly: true,
      ...change,
    });
  }
  return client.execute({
    operation: "finishPptx",
    revision,
    candidateId,
    profile,
  });
}

export function createPresentationTransforms(
  client: PptxClient,
  profile: Record<string, string>,
  host: {
    state(): PptxQuery;
    enqueue(operation: () => Promise<void>, kind?: "input"): Promise<void>;
    display(next: PptxQuery): Promise<void>;
    recover(): Promise<void>;
  },
) {
  const apply = async (change: PresentationTransform) => {
    try {
      await host.display(
        await transformPresentationSelection(
          client,
          host.state(),
          profile,
          change,
        ),
      );
    } catch (error) {
      await host.recover();
      throw rejectedTransformError(error);
    }
  };
  return {
    apply,
    offset(dx: number, dy: number, handle = 0, target?: PptxSelection) {
      return host.enqueue(
        () => {
          if (target)
            assertPresentationSelection(target, host.state().selection);
          return apply({ dx, dy, handle });
        },
        target ? "input" : undefined,
      );
    },
    frameValue(axis: FrameAxis, value: number, lockAspect = false) {
      const { selection } = host.state();
      return host.enqueue(() => apply({ axis, value, selection, lockAspect }));
    },
  };
}
