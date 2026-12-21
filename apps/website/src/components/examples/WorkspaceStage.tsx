import { useMemo, useRef, useState } from "react";
import type { EditorMode, Theme } from "@wasmoffice/ui/types";
import {
  getExampleCases,
  getExampleCategories,
  type ExampleCase,
} from "../../data/examples";
import { examplesHref, playgroundHref, type Locale } from "../../i18n/config";
import type { FormatId } from "../../i18n/types";
import { getUiMessages } from "../../i18n/ui";
import { LiveEditorStage, type DemoSource } from "../editor/LiveEditorStage";
import {
  ArrowLeftIcon,
  ArrowUpRightIcon,
  CodeIcon,
  FullscreenIcon,
  MoonIcon,
  PanelLeftIcon,
  SearchIcon,
  SunIcon,
  UploadIcon,
} from "../icons";
import { SourceCodeViewer } from "./SourceCodeViewer";

interface WorkspaceStageProps {
  locale: Locale;
  item: ExampleCase;
  standalone?: boolean;
}

const THEME_PRESET_BASES: readonly {
  id: "emerald" | "amber" | "teal-light" | "spacious";
  theme: Theme;
  vars: Record<string, string>;
}[] = [
  {
    id: "emerald",
    theme: "dark",
    vars: {
      "--wasmoffice-editor-accent": "#09bc8a",
      "--wasmoffice-editor-surface": "#04120e",
      "--wasmoffice-editor-workspace": "#010907",
      "--wasmoffice-editor-density": "1",
    },
  },
  {
    id: "amber",
    theme: "dark",
    vars: {
      "--wasmoffice-editor-accent": "#d97706",
      "--wasmoffice-editor-surface": "#1c140a",
      "--wasmoffice-editor-workspace": "#0f0b06",
      "--wasmoffice-editor-density": "1",
    },
  },
  {
    id: "teal-light",
    theme: "light",
    vars: {
      "--wasmoffice-editor-accent": "#0f766e",
      "--wasmoffice-editor-density": "1",
    },
  },
  {
    id: "spacious",
    theme: "dark",
    vars: {
      "--wasmoffice-editor-accent": "#09bc8a",
      "--wasmoffice-editor-font-size": "15px",
      "--wasmoffice-editor-density": "1.18",
    },
  },
];

function detectFormat(name: string): FormatId | null {
  const ext = name.split(".").at(-1)?.toLowerCase();
  if (ext === "docx") return "docx";
  if (ext === "xlsx" || ext === "csv" || ext === "tsv") return "xlsx";
  if (ext === "pptx") return "pptx";
  if (ext === "pdf") return "pdf";
  return null;
}

export function WorkspaceStage({
  locale,
  item,
  standalone = false,
}: WorkspaceStageProps) {
  const ui = getUiMessages(locale).workspace;
  const sourceUi = getUiMessages(locale).sourceCodeViewer;
  const categories = useMemo(() => getExampleCategories(locale), [locale]);
  const allCases = useMemo(() => getExampleCases(locale), [locale]);
  const frameRef = useRef<HTMLDivElement>(null);
  const fileInputRef = useRef<HTMLInputElement>(null);

  const [tab, setTab] = useState<"preview" | "source">("preview");
  const [editorTheme, setEditorTheme] = useState<Theme>("dark");
  const [editorMode, setEditorMode] = useState<EditorMode>("edit");
  const [themePresetId, setThemePresetId] = useState<
    "emerald" | "amber" | "teal-light" | "spacious"
  >("emerald");
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const [dirQuery, setDirQuery] = useState("");
  const [notice, setNotice] = useState<string | null>(null);
  const [uploaded, setUploaded] = useState<{ format: FormatId; file: File } | null>(
    null,
  );

  const themePresets = useMemo(
    () =>
      THEME_PRESET_BASES.map((base) => ({
        ...base,
        label: ui.themePresets[base.id],
      })),
    [ui],
  );
  const activePreset =
    themePresets.find((p) => p.id === themePresetId) ?? themePresets[0]!;

  const activeFormat: FormatId = uploaded ? uploaded.format : item.format;
  const activeSource: DemoSource = uploaded
    ? { kind: "file", file: uploaded.file }
    : item.mode === "blank"
      ? { kind: "blank", name: item.sampleName ?? `untitled.${item.format}` }
      : {
          kind: "url",
          name: item.sampleName ?? `sample.${item.format}`,
          url: item.sampleUrl ?? "/samples/business-report.docx",
        };

  const groupedCases = useMemo(() => {
    const q = dirQuery.trim().toLowerCase();
    return categories
      .filter((c) => c.id !== "all")
      .map((cat) => ({
        category: cat,
        items: allCases.filter((c) => {
          if (c.category !== cat.id) return false;
          if (!q) return true;
          return (
            c.title.toLowerCase().includes(q) ||
            c.format.toLowerCase().includes(q) ||
            c.tags.some((t) => t.toLowerCase().includes(q))
          );
        }),
      }))
      .filter((group) => group.items.length > 0);
  }, [allCases, categories, dirQuery]);

  const handleFilePick = (file: File) => {
    const fmt = detectFormat(file.name);
    if (!fmt) {
      setNotice(ui.unsupportedFormatNotice);
      window.setTimeout(() => setNotice(null), 2800);
      return;
    }
    setUploaded({ format: fmt, file });
    setTab("preview");
    setNotice(`${ui.loadedPrefix}${file.name}`);
    window.setTimeout(() => setNotice(null), 2800);
  };

  const handleFullscreen = () => {
    if (!frameRef.current) return;
    if (document.fullscreenElement) {
      void document.exitFullscreen();
    } else {
      void frameRef.current.requestFullscreen?.();
    }
  };

  const caseHref = (category: string, slug: string): string =>
    standalone
      ? playgroundHref(locale, category, slug)
      : examplesHref(locale, `${category}/${slug}`);

  return (
    <div
      ref={frameRef}
      className={
        standalone
          ? "flex h-screen w-full flex-col overflow-hidden bg-[#010907]"
          : "flex h-full min-h-0 w-full flex-col overflow-hidden bg-[#010907]"
      }
    >
      {/* Single slim 46px Showcase Workspace Bar */}
      <div className="flex min-h-[46px] shrink-0 flex-wrap items-center justify-between gap-2 border-b border-[#f4f7f514] bg-[#04120e] px-3 py-1.5 min-[640px]:px-4">
        <div className="flex min-w-0 items-center gap-2">
          <button
            type="button"
            onClick={() => setSidebarOpen((open) => !open)}
            aria-label={ui.toggleSidebarAria}
            aria-pressed={sidebarOpen}
            className={`inline-flex h-[30px] cursor-pointer items-center gap-1.5 rounded-full border px-2.5 text-[12px] transition-colors ${
              sidebarOpen
                ? "border-[#69ecbf52] bg-[#09bc8a24] text-[#69ecbf]"
                : "border-[#f4f7f51a] bg-[#f4f7f506] text-[#f4f7f5b8] hover:border-[#69ecbf3d] hover:text-[#f4f7f5]"
            }`}
          >
            <PanelLeftIcon className="h-3.5 w-3.5" />
            <span className="hidden min-[840px]:inline">{ui.casesBtn}</span>
          </button>

          <a
            href={
              standalone
                ? examplesHref(locale, `${item.category}/${item.slug}`)
                : examplesHref(locale)
            }
            className="inline-flex h-[30px] items-center gap-1 rounded-full px-2 text-[12px] text-[#f4f7f58f] transition-colors hover:text-[#f4f7f5]"
          >
            <ArrowLeftIcon className="h-3.5 w-3.5" />
            <span className="hidden min-[640px]:inline">
              {standalone ? ui.backLabel : ui.allLabel}
            </span>
          </a>

          <span className="h-3.5 w-[1px] bg-[#f4f7f51a]" aria-hidden="true" />

          <div className="flex min-w-0 items-center gap-2 px-1">
            <span
              className="h-2 w-2 shrink-0 rounded-full"
              style={{ backgroundColor: item.accent }}
              aria-hidden="true"
            />
            <h1 className="m-0 truncate text-[13px] font-medium text-[#f4f7f5] min-[640px]:text-[14px]">
              {item.title}
            </h1>
          </div>

          <div
            role="tablist"
            aria-label={ui.tabSwitcherAria}
            className="ml-1 inline-flex shrink-0 items-center rounded-full border border-[#f4f7f514] bg-[#010907] p-0.5"
          >
            <button
              type="button"
              role="tab"
              aria-selected={tab === "preview"}
              onClick={() => setTab("preview")}
              className={`inline-flex h-[26px] cursor-pointer items-center gap-1.5 rounded-full px-3 text-[12px] transition-colors ${
                tab === "preview"
                  ? "bg-[#09bc8a29] text-[#69ecbf]"
                  : "text-[#f4f7f58f] hover:text-[#f4f7f5]"
              }`}
            >
              <span className="h-1.5 w-1.5 rounded-full bg-[#69ecbf]" />
              <span>{ui.previewTab}</span>
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={tab === "source"}
              onClick={() => setTab("source")}
              className={`inline-flex h-[26px] cursor-pointer items-center gap-1.5 rounded-full px-3 text-[12px] transition-colors ${
                tab === "source"
                  ? "bg-[#09bc8a29] text-[#69ecbf]"
                  : "text-[#f4f7f58f] hover:text-[#f4f7f5]"
              }`}
            >
              <CodeIcon className="h-3.5 w-3.5" />
              <span>{ui.sourceTab(item.sourceFiles.length)}</span>
            </button>
          </div>
        </div>

        <div className="flex shrink-0 items-center gap-1.5">
          {item.mode === "custom-theme" && tab === "preview" ? (
            <div className="hidden items-center gap-1 min-[1080px]:flex">
              {themePresets.map((preset) => (
                <button
                  key={preset.id}
                  type="button"
                  onClick={() => setThemePresetId(preset.id)}
                  className={`h-[26px] cursor-pointer rounded-full border px-2.5 text-[11px] transition-colors ${
                    themePresetId === preset.id
                      ? "border-[#69ecbf52] bg-[#09bc8a24] text-[#69ecbf]"
                      : "border-[#f4f7f514] text-[#f4f7f58f] hover:text-[#f4f7f5]"
                  }`}
                >
                  {preset.label}
                </button>
              ))}
            </div>
          ) : null}

          <input
            ref={fileInputRef}
            type="file"
            hidden
            accept=".docx,.xlsx,.csv,.tsv,.pptx,.pdf"
            onChange={(e) => {
              const file = e.currentTarget.files?.[0];
              e.currentTarget.value = "";
              if (file) handleFilePick(file);
            }}
          />

          <button
            type="button"
            onClick={() => fileInputRef.current?.click()}
            className="inline-flex h-[28px] cursor-pointer items-center gap-1.5 rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] px-2.5 text-[12px] text-[#f4f7f5b8] transition-colors hover:border-[#69ecbf3d] hover:text-[#f4f7f5]"
          >
            <UploadIcon className="h-3.5 w-3.5" />
            <span className="hidden min-[1024px]:inline">{ui.openFile}</span>
          </button>

          {tab === "preview" ? (
            <>
              <button
                type="button"
                onClick={() =>
                  setEditorMode((m) => (m === "edit" ? "view" : "edit"))
                }
                className="h-[28px] cursor-pointer rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] px-2.5 text-[12px] text-[#f4f7f5b8] transition-colors hover:border-[#69ecbf3d] hover:text-[#f4f7f5]"
              >
                {editorMode === "edit" ? ui.editMode : ui.viewMode}
              </button>
              {item.mode !== "custom-theme" ? (
                <button
                  type="button"
                  onClick={() =>
                    setEditorTheme((t) => (t === "dark" ? "light" : "dark"))
                  }
                  aria-label={ui.toggleThemeAria}
                  className="inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-full border border-[#f4f7f51a] bg-[#f4f7f506] text-[#f4f7f5b8] transition-colors hover:border-[#69ecbf3d] hover:text-[#f4f7f5]"
                >
                  {editorTheme === "dark" ? (
                    <MoonIcon className="h-3.5 w-3.5" />
                  ) : (
                    <SunIcon className="h-3.5 w-3.5" />
                  )}
                </button>
              ) : null}
            </>
          ) : null}

          {!standalone ? (
            <a
              href={playgroundHref(locale, item.category, item.slug)}
              aria-label={ui.openPlaygroundAria}
              className="hidden h-[28px] items-center gap-1 rounded-full border border-[#69ecbf3d] bg-[#09bc8a1c] px-2.5 text-[12px] text-[#69ecbf] transition-colors hover:bg-[#09bc8a2e] min-[640px]:inline-flex"
            >
              <span>Playground</span>
              <ArrowUpRightIcon className="h-3.5 w-3.5" />
            </a>
          ) : null}

          <button
            type="button"
            onClick={handleFullscreen}
            aria-label={ui.fullscreenAria}
            className="inline-flex h-[28px] w-[28px] cursor-pointer items-center justify-center rounded-full border border-[#f4f7f51a] text-[#f4f7f5a3] transition-colors hover:border-[#69ecbf3d] hover:text-[#f4f7f5]"
          >
            <FullscreenIcon className="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      {/* Body: optional inline directory sidebar + full-height stage */}
      <div className="flex min-h-0 flex-1 overflow-hidden">
        {sidebarOpen ? (
          <aside className="wo-scroll flex w-[256px] shrink-0 flex-col overflow-y-auto border-r border-[#f4f7f514] bg-[#030d0a] p-3">
            <div className="relative mb-3">
              <SearchIcon className="pointer-events-none absolute top-1/2 left-2.5 h-3.5 w-3.5 -translate-y-1/2 text-[#f4f7f555]" />
              <input
                type="search"
                value={dirQuery}
                onChange={(e) => setDirQuery(e.currentTarget.value)}
                placeholder={ui.filterPlaceholder}
                className="w-full rounded-[8px] border border-[#f4f7f514] bg-[#010907] py-1.5 pr-3 pl-8 text-[12px] text-[#f4f7f5] placeholder:text-[#f4f7f555] focus:border-[#69ecbf4d] focus:outline-none"
              />
            </div>

            <div className="flex flex-col gap-4">
              {groupedCases.map(({ category, items }) => (
                <div key={category.id} className="flex flex-col gap-1">
                  <div className="flex items-center justify-between px-2 pb-1">
                    <span className="flex items-center gap-2 text-[11px] font-medium text-[#f4f7f570]">
                      <span
                        className="h-1.5 w-1.5 rounded-full"
                        style={{ backgroundColor: category.accent }}
                      />
                      {category.label}
                    </span>
                    <span className="font-mono text-[10px] text-[#f4f7f54d]">
                      {items.length}
                    </span>
                  </div>
                  {items.map((c) => {
                    const current =
                      c.category === item.category && c.slug === item.slug;
                    return (
                      <a
                        key={`${c.category}/${c.slug}`}
                        href={caseHref(c.category, c.slug)}
                        className={`rounded-[7px] px-2.5 py-1.5 text-[12px] transition-colors ${
                          current
                            ? "bg-[#09bc8a24] font-medium text-[#69ecbf]"
                            : "text-[#f4f7f5a3] hover:bg-[#f4f7f508] hover:text-[#f4f7f5]"
                        }`}
                      >
                        {c.title}
                      </a>
                    );
                  })}
                </div>
              ))}
            </div>
          </aside>
        ) : null}

        <div
          className="relative min-h-0 min-w-0 flex-1 overflow-hidden"
          onDragOver={(e) => e.preventDefault()}
          onDrop={(e) => {
            e.preventDefault();
            const f = e.dataTransfer.files[0];
            if (f) handleFilePick(f);
          }}
        >
          {tab === "preview" ? (
            <LiveEditorStage
              locale={locale}
              format={activeFormat}
              source={activeSource}
              theme={item.mode === "custom-theme" ? activePreset.theme : editorTheme}
              mode={editorMode}
              customToolbar={item.mode === "custom-slots"}
              customCssVars={
                item.mode === "custom-theme" ? activePreset.vars : undefined
              }
              height="100%"
              onStatusChange={(st) => {
                if (st.savedName) {
                  setNotice(`${ui.exportedPrefix}${st.savedName}`);
                  window.setTimeout(() => setNotice(null), 2800);
                }
              }}
            />
          ) : (
            <SourceCodeViewer
              files={item.sourceFiles}
              labels={sourceUi}
              height="100%"
            />
          )}
        </div>
      </div>

      {notice ? (
        <div
          role="status"
          className="fixed right-6 bottom-6 z-50 rounded-full border border-[#69ecbf52] bg-[#041510ee] px-5 py-2.5 text-[13px] text-[#f4f7f5] backdrop-blur-md"
        >
          {notice}
        </div>
      ) : null}
    </div>
  );
}
