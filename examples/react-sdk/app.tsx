import { useRef } from "react";
import { DocxEditor, type MountedEditor } from "@wasmoffice/react/docx";

export function Editor({ file }: { file: File }) {
  const ref = useRef<MountedEditor>(null);
  return <DocxEditor ref={ref} document={file} />;
}
