import { useEffect, useRef, useState } from "react";
import { ThumbnailBitmap } from "@wasmoffice/ui/thumbnails";
import type { PresentationEditor } from "../web/presentation-editor.js";

export function PptxPreview({
  editor,
  slide,
  revision,
  width,
  height,
}: {
  editor: PresentationEditor;
  slide: string;
  revision: number;
  width: number;
  height: number;
}) {
  const box = useRef<HTMLSpanElement>(null);
  const [visible, setVisible] = useState(false);
  const [bitmap, setBitmap] = useState<ImageBitmap>();

  useEffect(() => {
    const target = box.current;
    if (!target) return;
    const observer = new IntersectionObserver(
      ([entry]) => setVisible(!!entry?.isIntersecting),
      { rootMargin: "96px 0px" },
    );
    observer.observe(target);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    setBitmap(undefined);
    if (!visible) return;
    const abort = new AbortController();
    let image: ImageBitmap | undefined;
    const frame = requestAnimationFrame(() => {
      void editor.preview({ slide, revision, signal: abort.signal }).then(
        (result) => {
          if (abort.signal.aborted) {
            result.close();
            return;
          }
          image = result;
          setBitmap(result);
        },
        () => {},
      );
    });
    return () => {
      abort.abort();
      cancelAnimationFrame(frame);
      image?.close();
    };
  }, [editor, slide, revision, visible]);

  return (
    <span
      ref={box}
      className="wasmoffice-slide-preview"
      style={{ aspectRatio: width / height }}
      aria-hidden="true"
    >
      {bitmap && <ThumbnailBitmap bitmap={bitmap} />}
    </span>
  );
}
