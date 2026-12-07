/** Publish the latest visible semantic window after rendering. */
export class VirtualizedA11yProjector<T> {
  private pending: { value: T } | undefined;
  private cancel: (() => void) | undefined;
  private disposed = false;

  constructor(
    private readonly root: HTMLElement,
    private readonly project: (value: T) => void,
  ) {}

  schedule(value: T): void {
    if (this.disposed) return;
    this.pending = { value };
    if (this.cancel) return;
    const view = this.root.ownerDocument.defaultView;
    if (view?.requestIdleCallback) {
      const handle = view.requestIdleCallback(this.flush, { timeout: 80 });
      this.cancel = () => view.cancelIdleCallback(handle);
    } else {
      const handle = setTimeout(this.flush, 0);
      this.cancel = () => clearTimeout(handle);
    }
  }

  readonly flush = (): void => {
    this.cancel?.();
    this.cancel = undefined;
    const pending = this.pending;
    this.pending = undefined;
    if (pending) this.project(pending.value);
  };

  dispose(): void {
    this.disposed = true;
    this.cancel?.();
    this.cancel = undefined;
    this.pending = undefined;
  }
}

/** Order existing children without moving nodes already in place. */
export function orderSemanticChildren(
  parent: HTMLElement,
  children: Iterable<HTMLElement>,
): void {
  let cursor = parent.firstElementChild;
  for (const child of children) {
    if (cursor === child) cursor = child.nextElementSibling;
    else parent.insertBefore(child, cursor);
  }
  while (cursor) {
    const next = cursor.nextElementSibling;
    cursor.remove();
    cursor = next;
  }
}

export function setSemanticAttribute(
  node: HTMLElement,
  name: string,
  value: string | undefined,
): void {
  if (value === undefined) {
    if (node.hasAttribute(name)) node.removeAttribute(name);
  } else if (node.getAttribute(name) !== value) {
    node.setAttribute(name, value);
  }
}

export function setSemanticText(node: HTMLElement, value: string): void {
  if (node.textContent !== value) node.textContent = value;
}
