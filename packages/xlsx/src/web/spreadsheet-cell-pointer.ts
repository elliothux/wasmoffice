import { gridScrollChanged, scrollGridEdge } from "./spreadsheet-elements.js";
import { xlsxBounds } from "../core/xlsx-geometry.js";
import type { XlsxViewport } from "../core/xlsx.js";
import type { PointerHost } from "./spreadsheet-pointer.js";
import type { XlsxClient } from "./xlsx.js";
import {
  GestureOverlay,
  rectangleOutline,
} from "@open-document/web-core/gesture-overlay";

interface CellGesture {
  id: number;
  sheet: string;
  append: boolean;
  origin?: VisibleCell;
  appendAnchor?: string;
  crossed?: boolean;
  lastCell?: string;
  cancelled?: boolean;
  pending?: PointerEvent;
  departure?: { event: PointerEvent; address: string };
  sampling?: boolean;
  point?: PointerEvent;
  layoutId?: number;
}

interface VisibleCell {
  address: string;
  layoutId: number;
  left: number;
  right: number;
  top: number;
  bottom: number;
}

function contains(cell: VisibleCell, x: number, y: number): boolean {
  return x >= cell.left && x < cell.right && y >= cell.top && y < cell.bottom;
}

/** Hit-test the displayed grid so frozen panes, merges and RTL use the same cell coordinates. */
export function bindCellSelection(
  canvas: HTMLCanvasElement,
  viewport: HTMLElement,
  signal: AbortSignal,
  client: XlsxClient,
  host: PointerHost,
) {
  let active: CellGesture | undefined;
  let frame = 0;
  const highlight = new GestureOverlay(canvas);
  const clearReference = () => highlight.paint(undefined, 1);
  const options = { signal };
  const run = (action: () => Promise<void>, quiet = false) =>
    void host.run(action, quiet).catch((error: unknown) => {
      if (!signal.aborted) host.report(error);
    });

  function gridPoint(event: MouseEvent, layout: XlsxViewport, scale: number) {
    const rect = canvas.getBoundingClientRect();
    const { width, height } = layout.regions[0]!;
    const left = layout.rtl ? 0 : layout.headerWidth;
    const right = width - (layout.rtl ? layout.headerWidth : 0);
    const x = (event.clientX - rect.left) / scale;
    const y = (event.clientY - rect.top) / scale;
    return {
      x: Math.max(left, Math.min(right - 0.001, x)),
      y: Math.max(layout.headerHeight, Math.min(height - 0.001, y)),
      outside: x < left || x >= right || y < layout.headerHeight || y >= height,
    };
  }

  function visibleCell(layout: XlsxViewport, x: number, y: number) {
    for (const { cell, rect, clip } of layout.cells) {
      const visible = {
        address: cell.address,
        layoutId: layout.id,
        left: Math.max(rect.x, clip.x),
        right: Math.min(rect.x + rect.width, clip.x + clip.width),
        top: Math.max(rect.y, clip.y),
        bottom: Math.min(rect.y + rect.height, clip.y + clip.height),
      };
      if (contains(visible, x, y)) return visible;
    }
    return undefined;
  }

  async function select(
    gesture: CellGesture,
    event: PointerEvent,
    first: boolean,
    release = false,
    displayedAddress?: string,
  ) {
    if (gesture.cancelled || signal.aborted) return;
    if (first) await host.prepare();
    const { query, layout, scale, disabled } = host.current();
    if (
      gesture.cancelled ||
      disabled ||
      !layout?.cells.length ||
      query.sheet !== gesture.sheet
    )
      return;
    gesture.layoutId = layout.id;
    const { x, y, outside } = gridPoint(event, layout, scale);
    if (first && outside) return;
    const address =
      displayedAddress ??
      (await client.execute({
        operation: "hitXlsx",
        layoutId: layout.id,
        x,
        y,
      }));
    const appendAnchor = gesture.appendAnchor;
    if (
      gesture.cancelled ||
      (address === gesture.lastCell &&
        !(release && appendAnchor && !gesture.crossed)) ||
      (!first && !gesture.lastCell)
    )
      return;
    if (first && gesture.append) {
      const { top: row, left: column } = xlsxBounds(address);
      if (
        query.selection.areas.some(
          ({ top, bottom, left, right }) =>
            row >= top && row <= bottom && column >= left && column <= right,
        )
      ) {
        gesture.appendAnchor = gesture.lastCell = address;
        return;
      }
    }
    if (appendAnchor && (gesture.crossed || address !== appendAnchor)) {
      gesture.crossed = true;
      const start = xlsxBounds(appendAnchor);
      const end = xlsxBounds(address);
      if (
        address === appendAnchor ||
        query.selection.areas.some(
          ({ top, left, bottom, right }) =>
            top === Math.min(start.top, end.top) &&
            left === Math.min(start.left, end.left) &&
            bottom === Math.max(start.bottom, end.bottom) &&
            right === Math.max(start.right, end.right),
        )
      ) {
        // An exact append or a return to the selected anchor would toggle an area off.
        gesture.lastCell = address;
        return;
      }
    }
    const next = await client.execute({
      operation: "selectXlsx",
      revision: query.revision,
      sheet: query.sheet,
      range:
        appendAnchor && appendAnchor !== address
          ? `${appendAnchor}:${address}`
          : address,
      extend: !appendAnchor && (!first || event.shiftKey),
      append: !!appendAnchor || (first && gesture.append),
    });
    delete gesture.appendAnchor;
    gesture.lastCell = address;
    host.assign(next);
    if (first || appendAnchor) {
      await host.render();
      host.focus();
    } else {
      await host.renderSelection();
      host.changed();
    }
  }

  function scheduleEdge(gesture: CellGesture) {
    if (frame) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      if (active === gesture && gesture.point && gesture.lastCell)
        scrollGridEdge(viewport, gesture.point.clientX, gesture.point.clientY);
    });
  }

  function sample(gesture: CellGesture, event: PointerEvent) {
    gesture.pending = event;
    scheduleEdge(gesture);
    // Capture the displayed crossing before a later move can return to the origin.
    if (
      gesture.origin &&
      (!gesture.lastCell || gesture.appendAnchor) &&
      !gesture.crossed &&
      !gesture.departure
    ) {
      const { layout, scale } = host.current();
      if (!layout) return;
      const { x, y } = gridPoint(event, layout, scale);
      const origin = gesture.origin;
      if (origin.layoutId === layout.id && contains(origin, x, y)) return;
      const cell = visibleCell(layout, x, y);
      if (!cell || cell.address === origin.address) return;
      gesture.departure = { event, address: cell.address };
    }
    if (gesture.sampling) return;
    gesture.sampling = true;
    run(async () => {
      try {
        while (gesture.pending && active === gesture) {
          const point = gesture.pending;
          delete gesture.pending;
          await applyDeparture(gesture);
          if (!gesture.appendAnchor || !gesture.origin || gesture.crossed)
            await select(gesture, point, false);
        }
      } finally {
        gesture.sampling = false;
      }
    }, true);
  }

  async function applyDeparture(gesture: CellGesture) {
    const departure = gesture.departure;
    delete gesture.departure;
    if (departure && gesture.appendAnchor)
      await select(gesture, departure.event, false, false, departure.address);
  }

  function cancel() {
    clearReference();
    cancelAnimationFrame(frame);
    frame = 0;
    if (!active) return;
    active.cancelled = true;
    const { id } = active;
    active = undefined;
    if (canvas.hasPointerCapture(id)) canvas.releasePointerCapture(id);
    host.changed();
  }
  canvas.addEventListener(
    "pointerdown",
    (event) => {
      if (event.button !== 0 || active || host.current().disabled) return;
      event.preventDefault();
      const { layout, scale } = host.current();
      if (layout && !event.ctrlKey && !event.metaKey && !event.shiftKey) {
        const { x, y, outside } = gridPoint(event, layout, scale);
        const cell = outside ? undefined : visibleCell(layout, x, y);
        if (cell && host.reference(cell.address)) {
          const outline = rectangleOutline(
            cell.left,
            cell.top,
            cell.right - cell.left,
            cell.bottom - cell.top,
          );
          highlight.paint({ points: outline.points }, scale);
          return;
        }
      }
      const gesture: CellGesture = {
        id: event.pointerId,
        sheet: host.current().query.sheet,
        append: !event.shiftKey && (event.ctrlKey || event.metaKey),
      };
      if (gesture.append && layout) {
        const { x, y, outside } = gridPoint(event, layout, scale);
        const origin = outside ? undefined : visibleCell(layout, x, y);
        if (origin) gesture.origin = origin;
      }
      active = gesture;
      canvas.setPointerCapture(event.pointerId);
      run(() => select(gesture, event, true));
    },
    options,
  );
  canvas.addEventListener(
    "contextmenu",
    (event) => {
      // macOS also synthesizes a context menu for a Control-click.
      if (event.ctrlKey) {
        event.preventDefault();
        event.stopPropagation();
      }
    },
    options,
  );
  canvas.addEventListener(
    "pointermove",
    (event) => {
      const gesture = active;
      if (!gesture || gesture.id !== event.pointerId) return;
      gesture.point = event;
      sample(gesture, event);
    },
    options,
  );
  canvas.addEventListener(
    "pointerup",
    (event) => {
      const gesture = active;
      if (!gesture || gesture.id !== event.pointerId) return;
      active = undefined;
      cancelAnimationFrame(frame);
      frame = 0;
      canvas.releasePointerCapture(event.pointerId);
      // Queue the release before a following click, copy or save.
      run(async () => {
        const { layout, scale } = host.current();
        if (layout && gridScrollChanged(viewport, layout, scale))
          await host.render();
        await applyDeparture(gesture);
        await select(gesture, event, false, true);
        host.changed();
      });
    },
    options,
  );
  for (const type of ["pointercancel", "lostpointercapture"] as const)
    canvas.addEventListener(
      type,
      (event) => {
        if (
          active?.id === event.pointerId &&
          (type === "pointercancel" ||
            !canvas.hasPointerCapture(event.pointerId))
        )
          cancel();
      },
      options,
    );
  return {
    clearReference,
    prepareContextMenu(event: MouseEvent, pending: AbortSignal) {
      if (
        event.target !== canvas ||
        event.button !== 2 ||
        event.ctrlKey ||
        active
      )
        return;
      const sheet = host.current().query.sheet;
      return host.run(async () => {
        if (pending.aborted || host.current().disabled) return;
        await host.prepare();
        const { query, layout, scale } = host.current();
        if (pending.aborted || !layout?.cells.length || query.sheet !== sheet)
          return;
        const { x, y, outside } = gridPoint(event, layout, scale);
        if (outside) return;
        const address = await client.execute({
          operation: "hitXlsx",
          layoutId: layout.id,
          x,
          y,
        });
        if (pending.aborted) return;
        const { top, left } = xlsxBounds(address);
        const selected = query.selection.areas.some(
          (area) =>
            top >= area.top &&
            top <= area.bottom &&
            left >= area.left &&
            left <= area.right,
        );
        if (!selected || layout.objects.some((item) => item.selected)) {
          host.assign(
            await client.execute({
              operation: "selectXlsx",
              revision: query.revision,
              sheet,
              range: address,
            }),
          );
          await host.render();
        }
        if (!pending.aborted) host.focus();
      });
    },
    cancel,
    viewChanged() {
      if (active?.point && active.layoutId !== host.current().layout?.id)
        sample(active, active.point);
    },
    get active() {
      return !!active;
    },
  };
}
