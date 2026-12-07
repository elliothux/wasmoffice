import type { DocxCommand } from "../core/docx-command.js";
import type { FoundationSession } from "../core/foundation.js";
import { materializeImage } from "@open-document/web-core/image";
import type { DocxFragmentImages } from "../core/foundation.js";

/** Decode incoming resources before the core commits the table and media transaction. */
async function prepareDocxFragmentImages(
  client: FoundationSession,
  revision: number,
  fragment: string,
  kind: "body" | "cells" = "cells",
): Promise<void> {
  const resources = client.execute({
    operation: kind === "body" ? "bodyFragmentImages" : "tableFragmentImages",
    revision,
    fragment,
    preparePixels: true,
  });
  await prepareDocxImages(client, resources);
}

/** Decode only core-validated local resources and release every platform bitmap. */
async function prepareDocxImages(
  client: FoundationSession,
  resources: DocxFragmentImages,
): Promise<void> {
  for (const image of resources.images) {
    if (image.rgba) {
      client.execute({
        operation: "addImage",
        key: image.key,
        width: image.width,
        height: image.height,
        rgba: image.bytes,
      });
      continue;
    }
    const { bitmap, rgba } = await materializeImage({
      kind: "encoded",
      bytes: image.bytes,
      header: image,
    });
    try {
      client.execute({
        operation: "addImage",
        key: image.key,
        width: bitmap.width,
        height: bitmap.height,
        rgba,
      });
    } finally {
      bitmap.close();
    }
  }
}

export async function prepareDocxPaste(
  session: FoundationSession,
  command: DocxCommand,
): Promise<void> {
  if (
    command.operation === "pasteHtml" ||
    command.operation === "pasteMarkdown"
  ) {
    await prepareDocxImages(
      session,
      session.execute({
        operation: "markupImages",
        revision: command.revision,
        kind: command.operation === "pasteHtml" ? "html" : "markdown",
        input:
          command.operation === "pasteHtml" ? command.html : command.markdown,
        mode: command.mode,
        preparePixels: true,
      }),
    );
  } else if (command.operation === "pasteBodyFragment") {
    await prepareDocxFragmentImages(
      session,
      command.revision,
      command.fragment,
      "body",
    );
  } else if (
    command.operation === "editTable" &&
    command.change.action === "pasteFragment"
  ) {
    await prepareDocxFragmentImages(
      session,
      command.revision,
      command.change.fragment,
    );
  }
}
