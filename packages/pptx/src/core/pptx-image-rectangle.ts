import { DocumentError } from "@open-document/wasm/abi/session";

type Region = "crop" | "insets";

/** DrawingML stores each signed edge in thousandths of a percent. */
export function imageRectangleReason(kind: Region, edges: unknown): string {
  const crop = kind === "crop";
  const min = crop ? 0 : -21474.83648;
  const max = crop ? 0.99999 : 21474.83647;
  if (
    !Array.isArray(edges) ||
    edges.length !== 4 ||
    ![...edges].every(
      (edge: unknown) =>
        typeof edge === "number" &&
        Number.isFinite(edge) &&
        edge >= min &&
        edge <= max,
    )
  )
    return crop ? "Invalid picture crop" : "Invalid image destination insets";
  const units = edges.map((edge: number) => Math.round(edge * 100000));
  if (units[0]! + units[2]! >= 100000 || units[1]! + units[3]! >= 100000)
    return crop
      ? "Picture crop must retain a positive source area"
      : "Image destination must retain positive area";
  return "";
}

export function checkImageRectangle(kind: Region, edges: unknown): void {
  const message = imageRectangleReason(kind, edges);
  if (message)
    throw new DocumentError("invalid-image-rectangle", message, "", -1);
}
