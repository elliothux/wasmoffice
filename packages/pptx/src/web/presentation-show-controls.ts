// Match the editor's 16-unit outline icons without importing React in the web entry point.
const iconPaths = {
  previous: "M10.125 3.75 5.875 8l4.25 4.25",
  next: "M5.875 3.75 10.125 8l-4.25 4.25",
  up: "M3.75 10.125 8 5.875l4.25 4.25",
  fullscreen: "M2 5.5V2h3.5m5 0H14v3.5m0 5V14h-3.5m-5 0H2v-3.5",
  windowed: "M2 5.5h3.5V2m5 0v3.5H14m0 5h-3.5V14m-5 0v-3.5H2",
  more: "M3 8h.1m4.85 0h.1m4.85 0h.1",
  stop: "M5 3.5h6A1.5 1.5 0 0 1 12.5 5v6a1.5 1.5 0 0 1-1.5 1.5H5A1.5 1.5 0 0 1 3.5 11V5A1.5 1.5 0 0 1 5 3.5Z",
  pen: "M11.849 3.099l1.052 1.052a1.2 1.2 0 0 1 0 1.698L6 12.75l-3.75 1 1-3.75 6.901-6.901a1.2 1.2 0 0 1 1.698 0ZM9.25 4 12 6.75",
  pause: "M6 3.5v9m4-9v9",
  play: "M5.5 3.25 12 8l-6.5 4.75Z",
  presenter:
    "M3.5 2.5h9A1.5 1.5 0 0 1 14 4v6a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 10V4a1.5 1.5 0 0 1 1.5-1.5ZM5 14h6m-3-2.5V14m2.5-9v4",
  projection:
    "M3.5 2.5h9A1.5 1.5 0 0 1 14 4v6a1.5 1.5 0 0 1-1.5 1.5h-9A1.5 1.5 0 0 1 2 10V4a1.5 1.5 0 0 1 1.5-1.5ZM5 14h6m-3-2.5V14",
} as const;

export type ShowIcon = keyof typeof iconPaths;

export function showIcon(document: Document, name: ShowIcon): SVGSVGElement {
  const namespace = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(namespace, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("fill", "none");
  svg.setAttribute("stroke", "currentColor");
  svg.setAttribute("stroke-width", name === "more" ? "2" : "1.5");
  svg.setAttribute("stroke-linecap", "round");
  svg.setAttribute("stroke-linejoin", "round");
  svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(namespace, "path");
  path.setAttribute("d", iconPaths[name]);
  svg.append(path);
  return svg;
}

export function setShowButton(
  button: HTMLButtonElement,
  label: string,
  icon?: ShowIcon,
  text?: string,
): void {
  button.replaceChildren();
  if (icon) button.append(showIcon(button.ownerDocument, icon));
  if (text || !icon) {
    const span = button.ownerDocument.createElement("span");
    span.textContent = text ?? label;
    button.append(span);
  }
  button.setAttribute("aria-label", label);
}
