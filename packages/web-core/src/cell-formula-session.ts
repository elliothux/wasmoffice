import { InteractionSession } from "./interaction-session.js";

type CellEdit<T> =
  | { kind: "pending"; intent: object }
  | { kind: "editing"; target: T; input: string };

/** Owns the target and value shared by the grid and formula entry views. */
export class CellFormulaSession<T> {
  private readonly session = new InteractionSession<CellEdit<T>>();
  composing = false;

  get pending(): boolean {
    return this.session.value?.kind === "pending";
  }

  get active(): boolean {
    return this.session.active;
  }

  get draft(): T | undefined {
    const state = this.session.value;
    return state?.kind === "editing" ? state.target : undefined;
  }

  get input(): string {
    const state = this.session.value;
    return state?.kind === "editing" ? state.input : "";
  }

  defer(): object {
    const intent = {};
    this.session.begin({ kind: "pending", intent });
    return intent;
  }

  resume(intent: object): boolean {
    const state = this.session.value;
    if (state?.kind !== "pending" || state.intent !== intent) return false;
    this.session.take();
    return true;
  }

  begin(target: T, input: string): void {
    this.session.begin({ kind: "editing", target, input });
  }

  change(input: string): void {
    const state = this.session.value;
    if (state?.kind === "editing") this.session.update({ ...state, input });
  }

  clear(): void {
    this.session.take();
  }
}
