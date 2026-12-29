import {
  checkDocxBibliographyEdit,
  type DocxBibliographyEdit,
  checkDocxCitationEdit,
  type DocxCitationEdit,
  checkDocxSourceEdit,
  type DocxSources,
  type DocxSourceEdit,
} from "./docx-sources.js";
import {
  checkDocxIndexEdit,
  type DocxIndexes,
  type DocxIndexEdit,
} from "./docx-index.js";
import {
  checkDocxTocEdit,
  type DocxTableOfContents,
  type DocxTocEdit,
} from "./docx-toc.js";
import { checkSectionBreak } from "./docx-sections.js";

import { checkDocxProtection, type DocxProtection } from "./docx-protection.js";
import { protectionSalt } from "@wasmoffice/wasm/abi/protection-password";

import type { DocxSelection } from "./docx-hit.js";
import { type EditState } from "./docx-format.js";
import {
  type DocxSectionBreak,
  type DocxCaption,
  checkDocxCaption,
  type DocxBodyField,
  type DocxBodyPageField,
  checkBodyField,
} from "./docx-page.js";
import type { DocxRuntime } from "./docx-session.js";
export const docxFieldsCommands = {
  documentProtection(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxProtection>({
      operation: "documentProtection",
      revision,
    });
  },
  setDocumentProtection(
    session: DocxRuntime,
    {
      revision,
      enabled,
      password,
    }: { revision: number; enabled: boolean; password: string },
  ) {
    checkDocxProtection(enabled, password);
    return session.call<EditState>({
      operation: "setDocumentProtection",
      revision,
      enabled,
      password,
      passwordSalt: protectionSalt(enabled, password),
    });
  },
  bodyPageField(
    session: DocxRuntime,
    { revision, selection }: { revision: number; selection: DocxSelection },
  ): DocxBodyPageField {
    return session.call<DocxBodyPageField>({
      operation: "bodyPageField",
      revision,
      selection,
    });
  },
  editBodyPageField(
    session: DocxRuntime,
    {
      revision,
      selection,
      field,
    }: {
      revision: number;
      selection: DocxSelection;
      field: DocxBodyField;
    },
  ) {
    checkBodyField(field);
    return session.call<EditState>({
      operation: "editBodyPageField",
      revision,
      selection,
      field,
    });
  },
  insertBodyPageField(
    session: DocxRuntime,
    {
      revision,
      field,
    }: {
      revision: number;
      field: DocxBodyField;
    },
  ) {
    checkBodyField(field);
    return session.call<EditState>({
      operation: "insertBodyPageField",
      revision,
      field,
    });
  },
  insertSectionBreak(
    session: DocxRuntime,
    {
      revision,
      kind,
    }: {
      revision: number;
      kind: DocxSectionBreak;
    },
  ) {
    checkSectionBreak(kind);
    return session.call<EditState>({
      operation: "insertSectionBreak",
      revision,
      kind,
    });
  },
  insertCaption(
    session: DocxRuntime,
    {
      revision,
      caption,
    }: {
      revision: number;
      caption: DocxCaption;
    },
  ) {
    checkDocxCaption(caption);
    return session.call<EditState>({
      operation: "insertDocxCaption",
      revision,
      caption,
    });
  },
  tableOfContents(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxTableOfContents>({
      operation: "docxTableOfContents",
      revision,
    });
  },
  sources(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxSources>({ operation: "docxSources", revision });
  },
  editBibliography(
    session: DocxRuntime,
    {
      revision,
      change,
    }: {
      revision: number;
      change: DocxBibliographyEdit;
    },
  ) {
    checkDocxBibliographyEdit(change);
    return session.call<EditState>({
      operation: "editDocxBibliography",
      revision,
      change,
    });
  },
  editCitation(
    session: DocxRuntime,
    {
      revision,
      change,
    }: {
      revision: number;
      change: DocxCitationEdit;
    },
  ) {
    checkDocxCitationEdit(change);
    return session.call<EditState>({
      operation: "editDocxCitation",
      revision,
      change,
    });
  },
  editSource(
    session: DocxRuntime,
    { revision, change }: { revision: number; change: DocxSourceEdit },
  ) {
    checkDocxSourceEdit(change);
    return session.call<EditState>({
      operation: "editDocxSource",
      revision,
      change,
    });
  },
  indexes(session: DocxRuntime, { revision }: { revision: number }) {
    return session.call<DocxIndexes>({ operation: "docxIndexes", revision });
  },
  editIndex(
    session: DocxRuntime,
    {
      revision,
      change,
    }: {
      revision: number;
      change: DocxIndexEdit;
    },
  ) {
    checkDocxIndexEdit(change);
    return session.call<EditState>({
      operation: "editDocxIndex",
      revision,
      change,
    });
  },
  editTableOfContents(
    session: DocxRuntime,
    {
      revision,
      change,
    }: {
      revision: number;
      change: DocxTocEdit;
    },
  ) {
    checkDocxTocEdit(change);
    return session.call<EditState>({
      operation: "editDocxTableOfContents",
      revision,
      change,
    });
  },
};
