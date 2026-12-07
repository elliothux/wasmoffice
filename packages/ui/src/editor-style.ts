const sheets = new WeakMap<Document, CSSStyleSheet>();
const adopters = new WeakMap<ShadowRoot, number>();

export function refreshEditorStyles(document: Document, css: string): void {
  sheets.get(document)?.replaceSync(css);
  for (const host of document.querySelectorAll(".open-document-editor")) {
    const style = host.shadowRoot?.querySelector("style");
    if (style) style.textContent = css;
  }
}

export function mountEditorStyle(
  shadow: ShadowRoot,
  css: string,
  nonce?: string,
): () => void {
  const document = shadow.ownerDocument;
  const Sheet = document.defaultView?.CSSStyleSheet;
  if (
    nonce ||
    !Sheet ||
    !("adoptedStyleSheets" in shadow) ||
    typeof Sheet.prototype.replaceSync !== "function"
  ) {
    const style = document.createElement("style");
    if (nonce) style.nonce = nonce;
    style.textContent = css;
    shadow.append(style);
    return () => style.remove();
  }
  let sheet = sheets.get(document);
  if (!sheet) {
    sheet = new Sheet();
    sheet.replaceSync(css);
    sheets.set(document, sheet);
  }
  const shared = sheet;
  const count = adopters.get(shadow) ?? 0;
  if (!count)
    shadow.adoptedStyleSheets = [...shadow.adoptedStyleSheets, shared];
  adopters.set(shadow, count + 1);
  let attached = true;
  return () => {
    if (!attached) return;
    attached = false;
    const remaining = (adopters.get(shadow) ?? 1) - 1;
    if (remaining) adopters.set(shadow, remaining);
    else {
      adopters.delete(shadow);
      shadow.adoptedStyleSheets = shadow.adoptedStyleSheets.filter(
        (entry) => entry !== shared,
      );
    }
  };
}
