import { useMemo, useState } from "react";
import {
  getExampleCases,
  getExampleCategories,
  type ExampleCase,
  type ExampleCategoryId,
} from "../../data/examples";
import { examplesHref, type Locale } from "../../i18n/config";
import { getUiMessages, type UiMessages } from "../../i18n/ui";
import { ArrowUpRightIcon, FormatIcon } from "../icons";
import { FeatureIcon } from "../icons/FeatureIcons";

function CategoryIcon({
  id,
  accent,
}: {
  id: ExampleCategoryId | "all";
  accent: string;
}) {
  if (id === "docx" || id === "xlsx" || id === "pptx" || id === "pdf") {
    return <FormatIcon format={id} color={accent} className="h-4 w-4 shrink-0" />;
  }
  if (id === "sdk") {
    return <FeatureIcon id="components" color={accent} className="h-4 w-4 shrink-0" />;
  }
  if (id === "headless") {
    return <FeatureIcon id="headless" color={accent} className="h-4 w-4 shrink-0" />;
  }
  return (
    <svg
      viewBox="0 0 16 16"
      fill="none"
      stroke={accent}
      strokeWidth={1.4}
      strokeLinecap="round"
      strokeLinejoin="round"
      className="h-4 w-4 shrink-0"
      aria-hidden="true"
    >
      <rect x="2" y="2" width="5" height="5" rx="1.2" />
      <rect x="9" y="2" width="5" height="5" rx="1.2" />
      <rect x="2" y="9" width="5" height="5" rx="1.2" />
      <rect x="9" y="9" width="5" height="5" rx="1.2" />
    </svg>
  );
}

function CaseThumbnail({
  item,
  ui,
}: {
  item: ExampleCase;
  ui: UiMessages["examplesCatalog"];
}) {
  const accent = item.accent;

  // DOCX variants
  if (item.slug === "contract-review") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        <div
          className="flex h-[96px] w-full max-w-[200px] flex-col justify-between rounded-[6px] border p-3"
          style={{ borderColor: `${accent}4d`, backgroundColor: "#050f0c" }}
        >
          <div className="flex items-center justify-between">
            <div className="h-2 w-1/2 rounded-full" style={{ backgroundColor: `${accent}90` }} />
            <span className="rounded bg-[#09bc8a24] px-1.5 py-0.5 font-mono text-[8px] text-[#69ecbf]">
              {"{{var}}"}
            </span>
          </div>
          <div className="space-y-1.5">
            <div className="flex items-center gap-1">
              <div className="h-1.5 w-8 rounded bg-[#f4f7f530]" />
              <div className="h-2.5 w-14 rounded bg-[#09bc8a33]" />
            </div>
            <div className="flex items-center gap-1">
              <div className="h-1.5 w-10 rounded bg-[#f4f7f529]" />
              <div className="h-2.5 w-12 rounded bg-[#60a5fa33]" />
            </div>
            <div className="h-1.5 w-5/6 rounded bg-[#f4f7f51f]" />
          </div>
        </div>
      </div>
    );
  }

  if (item.slug === "blank-editor") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        <div className="flex h-[96px] w-[150px] flex-col items-center justify-center gap-2 rounded-[6px] border border-dashed border-[#60a5fa55] bg-[#061114]/60">
          <span className="flex h-7 w-7 items-center justify-center rounded-full border border-[#60a5fa4d] bg-[#60a5fa1a] text-[16px] leading-none text-[#60a5fa]">
            +
          </span>
          <span className="font-mono text-[9px] text-[#f4f7f566]">blank.docx</span>
        </div>
      </div>
    );
  }

  // XLSX variants
  if (item.slug === "financial-model") {
    return (
      <div className="grid h-[126px] w-full grid-cols-4 gap-1 rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        {ui.thumbFinHeaders.map((h) => (
          <div
            key={h}
            className="rounded px-1.5 py-1 text-[9px] font-medium"
            style={{ backgroundColor: `${accent}24`, color: accent }}
          >
            {h}
          </div>
        ))}
        {ui.thumbFinRows.map(
          (val, i) => (
            <div
              key={`${val}-${i}`}
              className="rounded border border-[#f4f7f50c] px-1.5 py-0.5 font-mono text-[9px] text-[#f4f7f58f]"
              style={{ backgroundColor: i % 4 === 3 ? `${accent}14` : "rgba(244,247,245,0.03)" }}
            >
              {val}
            </div>
          ),
        )}
      </div>
    );
  }

  if (item.slug === "sales-analysis") {
    return (
      <div className="flex h-[126px] w-full flex-col justify-center gap-2 rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] px-5">
        {[
          { label: ui.thumbRegions[0], w: "86%", val: "111%" },
          { label: ui.thumbRegions[1], w: "72%", val: "96%" },
          { label: ui.thumbRegions[2], w: "79%", val: "112%" },
          { label: ui.thumbRegions[3], w: "64%", val: "111%" },
        ].map((row) => (
          <div key={row.label} className="flex items-center gap-2.5">
            <span className="w-7 text-[9px] text-[#f4f7f58f]">{row.label}</span>
            <div className="h-2 flex-1 overflow-hidden rounded-full bg-[#f4f7f512]">
              <div
                className="h-full rounded-full"
                style={{ width: row.w, backgroundColor: `${accent}b8` }}
              />
            </div>
            <span className="w-8 text-right font-mono text-[9px]" style={{ color: accent }}>
              {row.val}
            </span>
          </div>
        ))}
      </div>
    );
  }

  if (item.slug === "blank-workbook") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        <div className="relative flex h-[96px] w-full max-w-[210px] items-center justify-center overflow-hidden rounded-[6px] border border-dashed border-[#34d39955] bg-[linear-gradient(to_right,#34d39910_1px,transparent_1px),linear-gradient(to_bottom,#34d39910_1px,transparent_1px)] bg-[size:26px_19px]">
          <span className="rounded-full border border-[#34d39955] bg-[#04120e] px-3 py-1 font-mono text-[9px] text-[#34d399]">
            + Sheet1.xlsx
          </span>
        </div>
      </div>
    );
  }

  // PPTX variants
  if (item.slug === "quarterly-review") {
    return (
      <div
        className="flex h-[126px] w-full items-center gap-2 rounded-[10px] border border-[#f4f7f510] p-3"
        style={{
          background: `radial-gradient(90% 90% at 80% 0%, ${accent}24 0%, #040d0a 75%)`,
        }}
      >
        <div className="flex h-full w-full flex-col justify-between rounded-[6px] border border-[#fb923c40] bg-[#07120e] p-3">
          <div className="h-2 w-24 rounded bg-[#f4f7f5b8]" />
          <div className="grid grid-cols-3 gap-2">
            {["4", "0", "Q4"].map((k) => (
              <div
                key={k}
                className="flex h-[46px] flex-col items-center justify-center rounded border border-[#09bc8a55] bg-[#09bc8a14]"
              >
                <span className="font-mono text-[13px] font-semibold text-[#69ecbf]">
                  {k}
                </span>
                <div className="mt-1 h-1 w-8 rounded bg-[#f4f7f529]" />
              </div>
            ))}
          </div>
        </div>
      </div>
    );
  }

  if (item.category === "pptx") {
    return (
      <div
        className="flex h-[126px] w-full items-center gap-2 rounded-[10px] border border-[#f4f7f510] p-3"
        style={{
          background: `radial-gradient(90% 90% at 90% 0%, ${accent}24 0%, #040d0a 75%)`,
        }}
      >
        <div className="flex flex-col gap-1.5">
          <div
            className="h-6 w-9 rounded border"
            style={{ borderColor: `${accent}88`, backgroundColor: `${accent}20` }}
          />
          <div className="h-6 w-9 rounded border border-[#f4f7f51c] bg-[#f4f7f508]" />
        </div>
        <div className="flex h-full flex-1 flex-col justify-between rounded-[6px] border border-[#f4f7f51c] bg-[#07120e] p-3">
          <div className="h-1.5 w-10 rounded-full" style={{ backgroundColor: accent }} />
          <div className="space-y-1.5">
            <div className="h-2.5 w-3/4 rounded bg-[#f4f7f5cc]" />
            <div className="h-1.5 w-1/2 rounded bg-[#f4f7f538]" />
          </div>
          <div className="flex gap-1.5">
            <div className="h-4 flex-1 rounded bg-[#f4f7f510]" />
            <div className="h-4 flex-1 rounded bg-[#f4f7f510]" />
          </div>
        </div>
      </div>
    );
  }

  // PDF variants
  if (item.slug === "release-checklist") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        <div
          className="flex h-[96px] w-full max-w-[196px] flex-col justify-between rounded-[6px] border p-3"
          style={{ borderColor: `${accent}50`, backgroundColor: "#06100d" }}
        >
          <div className="flex items-center justify-between">
            <span className="font-mono text-[8px] font-semibold" style={{ color: accent }}>
              REDACT
            </span>
            <span className="h-2 w-2 rounded-full bg-[#f87171]" />
          </div>
          <div className="space-y-1.5">
            <div className="flex items-center gap-1.5">
              <div className="h-2.5 w-2.5 rounded-sm bg-[#09bc8a66]" />
              <div className="h-2 flex-1 rounded bg-[#f4f7f52e]" />
            </div>
            <div className="flex items-center gap-1.5">
              <div className="h-2.5 w-2.5 rounded-sm bg-[#09bc8a66]" />
              <div className="h-2.5 flex-1 rounded bg-[#010907] ring-1 ring-[#f8717166]" />
            </div>
            <div className="flex items-center gap-1.5">
              <div className="h-2.5 w-2.5 rounded-sm bg-[#f4f7f529]" />
              <div className="h-2 w-2/3 rounded bg-[#f4f7f524]" />
            </div>
          </div>
        </div>
      </div>
    );
  }

  if (item.category === "pdf") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center gap-2 rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
        <div className="h-[88px] w-[66px] -rotate-3 rounded-[5px] border border-[#f4f7f520] bg-[#07110e]" />
        <div
          className="flex h-[96px] w-[76px] flex-col justify-between rounded-[5px] border p-2.5"
          style={{
            borderColor: `${accent}66`,
            background: `linear-gradient(180deg, ${accent}22 0%, #050f0c 100%)`,
          }}
        >
          <span className="font-mono text-[8px] font-semibold" style={{ color: accent }}>
            PDF
          </span>
          <div className="space-y-1">
            <div className="h-1.5 w-full rounded bg-[#f4f7f538]" />
            <div className="h-1.5 w-4/5 rounded bg-[#f4f7f529]" />
            <div className="h-2.5 w-full rounded bg-[#010907] ring-1 ring-[#f4f7f524]" />
          </div>
        </div>
        <div className="h-[88px] w-[66px] rotate-3 rounded-[5px] border border-[#f4f7f520] bg-[#07110e]" />
      </div>
    );
  }

  // SDK variants
  if (item.slug === "custom-theme-vars") {
    return (
      <div className="flex h-[126px] w-full flex-col items-center justify-center gap-3 rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] px-4">
        <div className="flex items-center gap-2.5">
          {["#09bc8a", "#d97706", "#0f766e", "#60a5fa"].map((swatch) => (
            <span
              key={swatch}
              className="h-7 w-7 rounded-full border border-[#f4f7f524]"
              style={{
                background: `radial-gradient(circle at 30% 30%, ${swatch}, #040c0a 90%)`,
              }}
            />
          ))}
        </div>
        <span className="font-mono text-[9px] text-[#f4f7f570]">
          --wasmoffice-editor-accent
        </span>
      </div>
    );
  }

  if (item.category === "sdk") {
    return (
      <div className="flex h-[126px] w-full flex-col overflow-hidden rounded-[10px] border border-[#f4f7f510] bg-[#040d0a]">
        <div className="flex items-center gap-1.5 border-b border-[#f4f7f514] bg-[#071611] px-3 py-2">
          <div className="h-3.5 w-14 rounded-full bg-[#09bc8a4d]" />
          <div className="h-3.5 w-8 rounded-full bg-[#f4f7f51a]" />
          <div className="h-3.5 w-8 rounded-full bg-[#f4f7f51a]" />
          <div className="ml-auto h-3.5 w-10 rounded-full border border-[#69ecbf55]" />
        </div>
        <div className="flex flex-1 flex-col justify-center gap-2 px-4">
          <div className="h-2 w-2/3 rounded bg-[#f4f7f533]" />
          <div className="h-2 w-1/2 rounded bg-[#f4f7f524]" />
          <span className="font-mono text-[9px] text-[#69ecbf]">slots.toolbar</span>
        </div>
      </div>
    );
  }

  // Headless variants
  if (item.slug === "local-exchange") {
    return (
      <div className="flex h-[126px] w-full items-center justify-center gap-3 rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] px-4">
        <div className="rounded-[8px] border border-[#60a5fa55] bg-[#60a5fa1a] px-3 py-2 font-mono text-[10px] text-[#60a5fa]">
          DOCX
        </div>
        <span className="font-mono text-[14px] text-[#69ecbf]">⇄</span>
        <div className="rounded-[8px] border border-[#f8717155] bg-[#f871711a] px-3 py-2 font-mono text-[10px] text-[#f87171]">
          PDF
        </div>
      </div>
    );
  }

  if (item.category === "headless") {
    return (
      <div className="flex h-[126px] w-full flex-col justify-center gap-1.5 rounded-[10px] border border-[#f4f7f510] bg-[#020806] px-4 font-mono text-[10px] text-[#a7f3d0]">
        <div>
          <span className="text-[#69ecbf]">$</span> node export.mjs
        </div>
        <div className="text-[#f4f7f566]">▸ Docx.open("report.docx")</div>
        <div className="text-[#f4f7f566]">▸ fillTemplate({"{"}...{"}"})</div>
        <div className="text-[#69ecbf]">✓ output.pdf written</div>
      </div>
    );
  }

  // Default DOCX business-report
  return (
    <div className="flex h-[126px] w-full items-center justify-center rounded-[10px] border border-[#f4f7f510] bg-[#040d0a] p-3">
      <div
        className="h-[96px] w-full max-w-[196px] rounded-[6px] border p-3"
        style={{
          borderColor: `${accent}55`,
          background: `radial-gradient(90% 90% at 85% 0%, ${accent}22 0%, #050f0c 80%)`,
        }}
      >
        <div className="h-2 w-3/5 rounded-full" style={{ backgroundColor: accent }} />
        <div className="mt-2.5 space-y-1.5">
          <div className="h-1.5 w-full rounded-full bg-[#f4f7f538]" />
          <div className="h-1.5 w-11/12 rounded-full bg-[#f4f7f529]" />
          <div className="h-1.5 w-4/5 rounded-full bg-[#f4f7f524]" />
        </div>
        <div className="mt-3 flex gap-1.5">
          <div className="h-3 w-10 rounded bg-[#60a5fa29]" />
          <div className="h-3 w-14 rounded bg-[#f4f7f514]" />
        </div>
      </div>
    </div>
  );
}

function ExampleCard({
  item,
  locale,
  ui,
}: {
  item: ExampleCase;
  locale: Locale;
  ui: UiMessages["examplesCatalog"];
}) {
  const href = examplesHref(locale, `${item.category}/${item.slug}`);
  const accentBg = `${item.accent}1f`;
  const accentBorder = `${item.accent}47`;

  return (
    <a
      href={href}
      className="group flex h-full flex-col justify-between overflow-hidden rounded-[14px] border border-[#f4f7f512] bg-[#070d0b] p-4 transition-all duration-200 hover:border-[#69ecbf42] hover:bg-[#0a1310]"
    >
      <div>
        <CaseThumbnail item={item} ui={ui} />
        <div className="mt-3.5 flex items-center justify-between gap-2 px-1">
          <span
            className="landa-mono-pill inline-flex rounded-full border px-2 py-0.5 text-[10px]"
            style={{
              borderColor: accentBorder,
              backgroundColor: accentBg,
              color: item.accent,
            }}
          >
            {item.badge}
          </span>
          <ArrowUpRightIcon className="h-3.5 w-3.5 text-[#f4f7f555] transition-transform group-hover:translate-x-0.5 group-hover:-translate-y-0.5 group-hover:text-[#69ecbf]" />
        </div>
        <h3 className="mt-2.5 px-1 text-[16px] font-medium text-[#f4f7f5] group-hover:text-[#69ecbf]">
          {item.title}
        </h3>
        <p className="mt-1 px-1 text-[13px] leading-[20px] text-[#f4f7f580]">
          {item.summary}
        </p>
      </div>

      <div className="mt-4 flex flex-wrap gap-1.5 px-1">
        {item.tags.slice(0, 2).map((tag) => (
          <span
            key={tag}
            className="rounded-full border border-[#f4f7f512] bg-[#f4f7f506] px-2.5 py-0.5 text-[11px] text-[#f4f7f58f]"
          >
            {tag}
          </span>
        ))}
      </div>
    </a>
  );
}

export function ExamplesCatalog({ locale }: { locale: Locale }) {
  const ui = getUiMessages(locale).examplesCatalog;
  const categories = useMemo(() => getExampleCategories(locale), [locale]);
  const cases = useMemo(() => getExampleCases(locale), [locale]);
  const [category, setCategory] = useState<ExampleCategoryId | "all">("all");

  const counts = useMemo(() => {
    const map: Record<string, number> = { all: cases.length };
    for (const item of cases) {
      map[item.category] = (map[item.category] ?? 0) + 1;
    }
    return map;
  }, [cases]);

  const filtered = useMemo(() => {
    if (category === "all") return cases;
    return cases.filter((item) => item.category === category);
  }, [cases, category]);

  return (
    <div className="mx-auto flex w-full max-w-[1440px] flex-col gap-8 px-5 pt-7 pb-20 min-[960px]:flex-row min-[960px]:px-8">
      {/* Sticky Category Rail */}
      <aside className="hidden w-[224px] shrink-0 min-[960px]:block">
        <div className="sticky top-6 flex flex-col gap-1">
          {categories.map((cat) => {
            const active = category === cat.id;
            return (
              <button
                key={cat.id}
                type="button"
                onClick={() => setCategory(cat.id)}
                className={`flex cursor-pointer items-center justify-between rounded-[9px] border px-3 py-2 text-left text-[13px] transition-colors ${
                  active
                    ? "border-[#69ecbf3d] bg-[#09bc8a1c] text-[#f4f7f5]"
                    : "border-transparent text-[#f4f7f599] hover:bg-[#f4f7f508] hover:text-[#f4f7f5]"
                }`}
              >
                <span className="flex items-center gap-2.5">
                  <CategoryIcon id={cat.id} accent={cat.accent} />
                  <span>{cat.label}</span>
                </span>
                <span className="font-mono text-[11px] text-[#f4f7f555]">
                  {counts[cat.id] ?? 0}
                </span>
              </button>
            );
          })}
        </div>
      </aside>

      {/* Main Grid */}
      <div className="min-w-0 flex-1">
        <div className="mb-5 flex items-center justify-between gap-4">
          <h1 className="landa-h2 text-[32px] leading-[40px] min-[810px]:text-[36px]">
            {ui.heading}
          </h1>
          <span className="font-mono text-[12px] text-[#f4f7f566]">
            {filtered.length}
          </span>
        </div>

        {/* Mobile Category Select */}
        <div className="mb-4 min-[960px]:hidden">
          <select
            aria-label={ui.categorySelectAria}
            value={category}
            onChange={(e) =>
              setCategory(e.currentTarget.value as ExampleCategoryId | "all")
            }
            className="w-full rounded-[10px] border border-[#f4f7f51a] bg-[#070d0b] px-4 py-2 text-[13px] text-[#f4f7f5]"
          >
            {categories.map((cat) => (
              <option key={cat.id} value={cat.id}>
                {cat.label} ({counts[cat.id] ?? 0})
              </option>
            ))}
          </select>
        </div>

        <div className="grid grid-cols-1 gap-4 min-[640px]:grid-cols-2 min-[1200px]:grid-cols-3">
          {filtered.map((item) => (
            <ExampleCard
              key={`${item.category}/${item.slug}`}
              item={item}
              locale={locale}
              ui={ui}
            />
          ))}
        </div>
      </div>
    </div>
  );
}
