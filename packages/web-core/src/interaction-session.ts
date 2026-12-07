/** One owner for the transient state of an interaction. */
export class InteractionSession<T> {
  private state: { value: T } | undefined;

  get active(): boolean {
    return this.state !== undefined;
  }

  get value(): T | undefined {
    return this.state?.value;
  }

  begin(value: T): boolean {
    if (this.state) return false;
    this.state = { value };
    return true;
  }

  update(value: T): void {
    if (this.state) this.state.value = value;
  }

  take(): T | undefined {
    const value = this.value;
    this.state = undefined;
    return value;
  }
}

/** Coalesce local pointer previews to one per display frame. */
export class PointerTransformSession<T> {
  private readonly session = new InteractionSession<T>();
  private frame: number | undefined;

  constructor(private readonly preview: (value: T) => void) {}

  get value(): T | undefined {
    return this.session.value;
  }

  update(value: T): void {
    if (!this.session.begin(value)) this.session.update(value);
    this.requestPreview();
  }

  requestPreview(): void {
    if (!this.session.active || this.frame !== undefined) return;
    this.frame = requestAnimationFrame(() => {
      this.frame = undefined;
      const value = this.session.value;
      if (value !== undefined) this.preview(value);
    });
  }

  finish(): T | undefined {
    if (this.frame !== undefined) cancelAnimationFrame(this.frame);
    this.frame = undefined;
    return this.session.take();
  }
}
