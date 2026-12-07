import { Command } from "@open-document/ui/controls";
import { PdfDraftForm } from "./pdf-draft-form.js";
import { messages } from "@open-document/ui/messages";
import type { PanelProps } from "./context.js";
import { pdfReason } from "./pdf-messages.js";
import { ImageInput, usePdfObjects } from "./objects.js";
import { Icon } from "@open-document/ui/icons";

export type PdfPropertyTask =
  "content" | "annotations" | "forms" | "metadata" | "pages";

export function PdfProperties({
  controller,
  state,
  file,
  disabled,
  task,
}: PanelProps & { task: PdfPropertyTask }) {
  const objectState = usePdfObjects(
    file.editor,
    state.document?.revision ?? 0,
    file.editor.snapshot.page,
    task === "content",
  );
  const editor = file.editor,
    data = editor.getSnapshot().data,
    t = messages(state.locale);
  const label = {
    content: t.pdfPageObject,
    annotations: t.pdfAnnotation,
    forms: t.pdfFormField,
    metadata: t.pdfMetadataField,
  };
  return (
    <>
      {task !== "pages" && (
        <label>
          {label[task]}
          <select
            aria-label={label[task]}
            value={data.property}
            disabled={disabled || state.document?.draft}
            onChange={(event) =>
              controller.run(() =>
                editor.chooseProperty(event.currentTarget.value),
              )
            }
          >
            <option value="">{t.choose}</option>
            {task === "content" &&
              objectState.objects.map((object, index) => (
                <option key={object.id} value={`object:${object.id}`}>
                  {object.kind === "text"
                    ? object.text.slice(0, 32)
                    : `${state.locale === "zh-CN" ? "图片" : "Image"} ${index + 1}`}
                </option>
              ))}
            {task === "metadata" &&
              Object.entries(
                state.locale === "zh-CN"
                  ? {
                      Title: "标题",
                      Author: "作者",
                      Subject: "主题",
                      Keywords: "关键词",
                    }
                  : {
                      Title: "Title",
                      Author: "Author",
                      Subject: "Subject",
                      Keywords: "Keywords",
                    },
              ).map(([key, label]) => (
                <option key={key} value={`metadata:${key}`}>
                  {label}
                </option>
              ))}
            {task === "forms" &&
              data.query.fields.map((field) => (
                <option key={field.id} value={`field:${field.id}`}>
                  {field.name || field.id}
                </option>
              ))}
            {task === "annotations" &&
              data.query.annotations
                .filter((annotation) => annotation.kind !== "Widget")
                .map((annotation) => (
                  <option
                    key={annotation.id}
                    value={`annotation:${annotation.id}`}
                  >
                    {annotation.kind}: {annotation.text || annotation.id}
                  </option>
                ))}
          </select>
        </label>
      )}
      {data.property && (
        <PdfDraftForm
          editor={editor}
          disabled={
            !!state.document?.paused || data.applying || !!data.propertyReason
          }
          locale={state.locale}
        />
      )}
      {objectState.error && (
        <p role="status">{pdfReason(state.locale, objectState.error)}</p>
      )}
      {data.propertyReason && (
        <p role="status">{pdfReason(state.locale, data.propertyReason)}</p>
      )}
      {data.property && (
        <div className="flex gap-1">
          <button
            type="button"
            disabled={
              disabled ||
              !data.property ||
              !!data.propertyReason ||
              data.applying ||
              state.document?.composition
            }
            onClick={() => controller.run(() => editor.applyDraft())}
          >
            <Icon name="check" />
            {t.applyProperty}
          </button>
          <button
            type="button"
            disabled={
              disabled ||
              !data.property ||
              data.applying ||
              state.document?.composition
            }
            onClick={() => controller.run(() => editor.cancelDraft())}
          >
            <Icon name="close" />
            {t.cancelProperty}
          </button>
        </div>
      )}
      {task === "forms" && data.property.startsWith("field:") && (
        <div className="flex gap-1">
          <Command
            label={
              state.locale === "zh-CN"
                ? "字段位置与设计"
                : "Field position and design"
            }
            icon="adjust"
            disabled={disabled || !!state.document?.draft}
            action={() => controller.run(() => editor.beginFieldDesign())}
          />
          <Command
            label={state.locale === "zh-CN" ? "复制字段" : "Copy field"}
            disabled={
              disabled ||
              !!state.document?.draft ||
              (!!data.propertyReason &&
                data.propertyReason !== "Read-only PDF field")
            }
            action={() => controller.run(() => editor.beginFieldCopy())}
          />
          <Command
            label={state.locale === "zh-CN" ? "重命名字段" : "Rename field"}
            disabled={
              disabled ||
              !!state.document?.draft ||
              (!!data.propertyReason &&
                data.propertyReason !== "Read-only PDF field")
            }
            action={() => controller.run(() => editor.beginFieldRename())}
          />
          <Command
            label={state.locale === "zh-CN" ? "删除字段" : "Delete field"}
            icon="trash"
            disabled={
              disabled ||
              !!state.document?.draft ||
              (!!data.propertyReason &&
                data.propertyReason !== "Read-only PDF field")
            }
            action={() => controller.run(() => editor.deleteField())}
          />
        </div>
      )}
      {task === "annotations" && data.property.startsWith("annotation:") && (
        <button
          type="button"
          disabled={disabled || state.document?.draft || !!data.propertyReason}
          onClick={() => controller.run(() => editor.deleteAnnotation())}
        >
          <Icon name="trash" />
          {t.deleteAnnotation}
        </button>
      )}
      {task === "content" && data.property.startsWith("object:") && (
        <>
          <button
            type="button"
            disabled={
              disabled || !!state.document?.draft || !!data.propertyReason
            }
            onClick={() => controller.run(() => editor.deleteObject())}
          >
            {state.locale === "zh-CN" ? "删除对象" : "Delete object"}
          </button>
          {objectState.objects.find(
            (object) => `object:${object.id}` === data.property,
          )?.kind === "image" && (
            <>
              <Command
                label={
                  state.locale === "zh-CN"
                    ? "裁剪图片外观"
                    : "Crop image appearance"
                }
                icon="crop"
                disabled={
                  disabled || !!state.document?.draft || !!data.propertyReason
                }
                action={() => controller.run(() => editor.beginImageCrop())}
              />
              <ImageInput
                controller={controller}
                state={state}
                file={file}
                disabled={
                  disabled || !!state.document?.draft || !!data.propertyReason
                }
                replace
              />
            </>
          )}
        </>
      )}
    </>
  );
}
