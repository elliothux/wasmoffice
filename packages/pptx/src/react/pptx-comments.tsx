import { pptxReason } from "../web/presentation-messages.js";
import { useEffect, useState } from "react";
import {
  checkPptxSlideEdit,
  type PptxComment,
  type PptxSlideEdit,
} from "../web/pptx.js";
import type { PanelProps } from "./panels.js";
import { messages } from "@open-document/ui/messages";
import { pptxCommentTextUnits } from "@open-document/wasm/engine-source";
import { Icon } from "@open-document/ui/icons";
import { useTargetDraft } from "@open-document/ui/target-draft";

export function PptxComments(props: PanelProps) {
  const { controller, state, file, disabled } = props;
  const [text, setText] = useState("");
  const [parent, setParent] = useState<string | null>(null);
  const [error, setError] = useState("");
  const comments =
    file.format === "pptx" ? file.editor.query.comments : undefined;
  function changeParent(id: string | null) {
    setParent(id);
    setText("");
    setError("");
  }
  useEffect(() => {
    if (parent && !comments?.items.some((item) => item.id === parent))
      changeParent(null);
  }, [comments, parent]);
  if (file.format !== "pptx" || !comments) return null;
  const editor = file.editor,
    slide = editor.query.slide,
    t = messages(state.locale);
  const author = controller.options.commentAuthor;
  const roots = comments.items.filter((item) => item.parent === null);
  return (
    <fieldset disabled={disabled || !!comments.reason}>
      <legend>
        <Icon name="comment-count" />
        {t.slideComments}
      </legend>
      {comments.reason && <p>{pptxReason(state.locale, comments.reason)}</p>}
      <ul>
        {roots.map((root) => (
          <li key={root.id}>
            <CommentEntry {...props} entry={root} />
            {root.status !== null && (
              <button
                type="button"
                onClick={() =>
                  controller.run(() =>
                    editor.editSlides(
                      {
                        action: "commentStatus",
                        id: root.id,
                        status:
                          root.status === "active" ? "resolved" : "active",
                      },
                      slide,
                    ),
                  )
                }
              >
                {root.status === "active" ? t.commentResolve : t.commentReopen}
              </button>
            )}
            <button
              type="button"
              disabled={!author}
              onClick={() => {
                if (root.id !== parent) changeParent(root.id);
              }}
            >
              <Icon name="check" />
              {t.commentReply}
            </button>
            <ul>
              {comments.items
                .filter((item) => item.parent === root.id)
                .map((reply) => (
                  <li key={reply.id}>
                    <CommentEntry {...props} entry={reply} />
                  </li>
                ))}
            </ul>
          </li>
        ))}
      </ul>
      <form
        onSubmit={(event) => {
          event.preventDefault();
          if (!author) return;
          const change: PptxSlideEdit = {
            action: "commentAdd",
            text,
            author,
            date: new Date().toISOString(),
            parent,
          };
          try {
            checkPptxSlideEdit(change);
          } catch (error) {
            setError(String(error));
            return;
          }
          setError("");
          controller.run(async () => {
            await editor.editSlides(change, slide);
            changeParent(null);
          });
        }}
      >
        {parent && (
          <p>
            {comments.items.find((item) => item.id === parent)?.text}
            <button type="button" onClick={() => changeParent(null)}>
              <Icon name="close" />
              {t.cancel}
            </button>
          </p>
        )}
        <label>
          {parent ? t.commentReplyText : t.commentText}
          <textarea
            aria-label={parent ? t.commentReplyText : t.commentText}
            value={text}
            maxLength={pptxCommentTextUnits}
            disabled={!author}
            onChange={(event) => setText(event.currentTarget.value)}
          />
        </label>
        <button type="submit" disabled={!author || !text.trim()}>
          {parent ? t.commentReply : t.commentAdd}
        </button>
      </form>
      {!author && <p>{t.commentAuthorRequired}</p>}
      {error && <p role="alert">{pptxReason(state.locale, error)}</p>}
    </fieldset>
  );
}

function CommentEntry({
  controller,
  state,
  file,
  entry,
}: PanelProps & { entry: PptxComment }) {
  const documentId = state.document?.documentId;
  const slide = file.format === "pptx" ? file.editor.query.slide : undefined;
  const draft = useTargetDraft(
    `${documentId}:${slide}:${entry.id}`,
    entry.text,
  );
  const text = draft.value;
  const [error, setError] = useState("");
  if (file.format !== "pptx") return null;
  const editor = file.editor,
    t = messages(state.locale);
  return (
    <article aria-label={entry.id}>
      <p>
        {entry.author}
        {entry.date && (
          <>
            {" "}
            <time dateTime={entry.date}>{entry.date}</time>
          </>
        )}
      </p>
      {entry.status === "resolved" && <p>{t.commentResolved}</p>}
      {entry.status === "closed" && <p>{t.commentClosed}</p>}
      <form
        onFocus={draft.onFocus}
        onBlur={draft.onBlur}
        onSubmit={(event) => {
          event.preventDefault();
          const change: PptxSlideEdit = {
            action: "commentUpdate",
            id: entry.id,
            text,
          };
          try {
            checkPptxSlideEdit(change);
          } catch (error) {
            setError(String(error));
            return;
          }
          setError("");
          draft.commit(text, () =>
            controller.run(() => editor.editSlides(change, slide)),
          );
        }}
      >
        <label>
          {t.commentText}
          <textarea
            aria-label={t.commentText}
            value={text}
            maxLength={pptxCommentTextUnits}
            onChange={(event) => draft.setValue(event.currentTarget.value)}
          />
        </label>
        <button type="submit" disabled={!text.trim() || text === entry.text}>
          <Icon name="check" />
          {t.commentUpdate}
        </button>
        <button
          type="button"
          onClick={() =>
            controller.run(() =>
              editor.editSlides(
                { action: "commentRemove", id: entry.id },
                slide,
              ),
            )
          }
        >
          <Icon name="trash" />
          {t.commentRemove}
        </button>
      </form>
      {error && <p role="alert">{pptxReason(state.locale, error)}</p>}
    </article>
  );
}
