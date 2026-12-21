import { useRef, useState } from "react";
import type { EditorMode, Theme } from "@wasmoffice/ui/types";
import type { Locale } from "../../i18n/config";
import type { FormatId, HomeMessages } from "../../i18n/types";
import { getUiMessages } from "../../i18n/ui";
import { LiveEditorStage, type DemoSource } from "../editor/LiveEditorStage";
import {
  FormatIcon,
  FullscreenIcon,
  MoonIcon,
  SunIcon,
  UploadIcon,
} from "../icons";

interface HomeDemoStageProps {
  locale: Locale;
  messages: HomeMessages["demo"];
}

function detectFormat(filename: string): FormatId | null {
  const ext = filename.split(".").at(-1)?.toLowerCase();
  if (ext === "docx") return "docx";
  if (ext === "xlsx" || ext === "csv" || ext === "tsv") return "xlsx";
  if (ext === "pptx") return "pptx";
  if (ext === "pdf") return "pdf";
  return null;
}

export function HomeDemoStage({ locale, messages }: HomeDemoStageProps) {
  const ui = getUiMessages(locale).homeDemo;
  const [activeTab, setActiveTab] = useState<FormatId>("xlsx");
  const [editorTheme, setEditorTheme] = useState<Theme>("dark");
  const [editorMode, setEditorMode] = useState<EditorMode>("edit");
  const [localFile, setLocalFile] = useState<{ format: FormatId; file: File } | null>(
    null,
  );
  const [notice, setNotice] = useState<string | null>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const tabMeta =
    messages.tabs.find((t) => t.id === activeTab) ?? messages.tabs[0]!;

  const source: DemoSource =
    localFile && localFile.format === activeTab
      ? { kind: "file", file: localFile.file }
      : {
          kind: "url",
          name: tabMeta.sampleName,
          url: tabMeta.sampleUrl,
        };

  const handleFilePick = (file: File) => {
    const fmt = detectFormat(file.name);
    if (!fmt) {
      setNotice(ui.unsupportedFormatNotice);
      window.setTimeout(() => setNotice(null), 2800);
      return;
    }
    setLocalFile({ format: fmt, file });
    setActiveTab(fmt);
  };

  return (
    <section
      id="live-demo"
      className="relative z-10 mx-auto w-full max-w-[1440px] px-3 pb-[96px] min-[810px]:px-6 min-[1440px]:pb-[128px]"
    >
      {/* Wide, tall, IDE-grade embedded editor frame with integrated format tabs */}
      <div
        className="overflow-hidden rounded-[14px] border border-[#69ecbf2e] bg-[#040c0a]"
        style={{
          boxShadow:
            "0 30px 96px rgba(0, 0, 0, 0.65), inset 0 1px 0 rgba(105, 236, 191, 0.2)",
        }}
      >
        <div className="flex min-h-[46px] flex-wrap items-center justify-between gap-2 border-b border-[#f4f7f512] bg-[#04120e] px-2.5 py-1.5 min-[810px]:px-3">
          <div
            role="tablist"
            aria-label={ui.tablistAria}
            className="flex min-w-0 flex-wrap items-center gap-1"
          >
            {messages.tabs.map((tab) => {
              const selected = tab.id === activeTab;
              return (
                <button
                  key={tab.id}
                  type="button"
                  role="tab"
                  aria-selected={selected}
                  onClick={() => {
                    setActiveTab(tab.id);
                    if (localFile && localFile.format !== tab.id) {
                      setLocalFile(null);
                    }
                  }}
                  style={
                    selected
                      ? {
                          backgroundColor: `${tab.accent}1a`,
                          boxShadow: `inset 0 0 0 1px ${tab.accent}52`,
                        }
                      : undefined
                  }
                  className={`group inline-flex h-[32px] cursor-pointer items-center gap-2 rounded-[8px] px-3 text-[12.5px] font-medium whitespace-nowrap transition-all duration-200 ${
                    selected
                      ? "text-[#f4f7f5]"
                      : "text-[#f4f7f594] hover:bg-[#f4f7f508] hover:text-[#f4f7f5]"
                  }`}
                >
                  <FormatIcon
                    format={tab.id}
                    color={tab.accent}
                    className={`h-4 w-4 shrink-0 transition-opacity ${
                      selected ? "opacity-100" : "opacity-75 group-hover:opacity-100"
                    }`}
                  />
                  <span>{tab.label}</span>
                </button>
              );
            })}
          </div>

          <div className="flex shrink-0 items-center gap-1.5">
            <input
              ref={fileInputRef}
              type="file"
              hidden
              accept=".docx,.xlsx,.csv,.tsv,.pptx,.pdf"
              onChange={(e) => {
                const f = e.currentTarget.files?.[0];
                e.currentTarget.value = "";
                if (f) handleFilePick(f);
              }}
            />

            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              className="inline-flex h-[28px] cursor-pointer items-center gap-1.5 rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] px-3 text-[12px] text-[#f4f7f5c4] transition-colors hover:border-[#69ecbf40] hover:text-[#f4f7f5]"
            >
              <UploadIcon className="h-3.5 w-3.5" />
              <span className="hidden min-[520px]:inline">
                {messages.openLocalFile}
              </span>
            </button>

            <button
              type="button"
              onClick={() =>
                setEditorMode((m) => (m === "edit" ? "view" : "edit"))
              }
              className="h-[28px] cursor-pointer rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] px-3 text-[12px] text-[#f4f7f5c4] transition-colors hover:border-[#69ecbf40] hover:text-[#f4f7f5]"
            >
              {editorMode === "edit" ? messages.editMode : messages.viewMode}
            </button>

            <button
              type="button"
              onClick={() =>
                setEditorTheme((t) => (t === "dark" ? "light" : "dark"))
              }
              aria-label={ui.themeToggleAria}
              className="inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] text-[#f4f7f5c4] transition-colors hover:border-[#69ecbf40] hover:text-[#f4f7f5]"
            >
              {editorTheme === "dark" ? (
                <MoonIcon className="h-3.5 w-3.5" />
              ) : (
                <SunIcon className="h-3.5 w-3.5" />
              )}
            </button>

            <a
              href={tabMeta.playgroundHref}
              className="inline-flex h-[28px] items-center gap-1 rounded-full border border-[#69ecbf42] bg-[#09bc8a1c] px-3 text-[12px] font-medium text-[#69ecbf] transition-colors hover:bg-[#09bc8a30]"
            >
              <FullscreenIcon className="h-3.5 w-3.5" />
              <span className="hidden min-[520px]:inline">
                {messages.fullscreen}
              </span>
            </a>
          </div>
        </div>

        <LiveEditorStage
          locale={locale}
          format={activeTab}
          source={source}
          theme={editorTheme}
          mode={editorMode}
          height="clamp(660px, 82vh, 840px)"
          onStatusChange={(status) => {
            if (status.savedName) {
              setNotice(`${ui.exportedPrefix}${status.savedName}`);
              window.setTimeout(() => setNotice(null), 2800);
            }
          }}
        />
      </div>

      {notice ? (
        <div
          role="status"
          className="fixed right-6 bottom-6 z-50 rounded-full border border-[#69ecbf52] bg-[#041510ee] px-5 py-2.5 text-[13px] text-[#f4f7f5] backdrop-blur-md"
        >
          {notice}
        </div>
      ) : null}
    </section>
  );
}
