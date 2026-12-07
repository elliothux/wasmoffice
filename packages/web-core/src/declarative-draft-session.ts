import { InteractionSession } from "./interaction-session.js";

/** Baseline and candidate state for a controlled input projection. */
export class DeclarativeDraftSession<T> {
  private readonly session = new InteractionSession<T>();

  constructor(public baseline: T) {}

  get value(): T {
    return this.session.value ?? this.baseline;
  }

  update(value: T): void {
    if (!this.session.begin(value)) this.session.update(value);
  }

  reset(value: T = this.baseline): void {
    this.baseline = value;
    this.session.take();
  }
}
