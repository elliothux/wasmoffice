import { useEffect, useState } from "react";
import { docsHref, type Locale } from "../../i18n/config";
import type {
  HomeMessages,
  IntegrationRuntimeId,
  IntegrationSnippet,
} from "../../i18n/types";
import { CheckIcon, CopyIcon } from "../icons";
import { LanguageIcon } from "../icons/LanguageIcons";
import { SpringAppear } from "../motion/FadeIn";
import { HalftoneWordmark } from "../motion/HalftoneWordmark";
import { OrbitGlowButton } from "../motion/OrbitGlowButton";

export const RUNTIME_CHANGE_EVENT = "wasmoffice:runtime-change";

export type InstallSnippet = Pick<
  IntegrationSnippet,
  "id" | "label" | "installCmd" | "installPrefix"
>;

interface HeroSectionProps {
  locale: Locale;
  messages: HomeMessages["hero"];
  snippets: readonly InstallSnippet[];
}

export function HeroSection({ locale, messages, snippets }: HeroSectionProps) {
  const [activeId, setActiveId] = useState<IntegrationRuntimeId>("react");
  const [copied, setCopied] = useState(false);

  const snippet = snippets.find((s) => s.id === activeId) ?? snippets[0]!;

  useEffect(() => {
    const onRuntimeChange = (event: Event): void => {
      const custom = event as CustomEvent<IntegrationRuntimeId>;
      if (custom.detail && custom.detail !== activeId) {
        setActiveId(custom.detail);
        setCopied(false);
      }
    };
    window.addEventListener(RUNTIME_CHANGE_EVENT, onRuntimeChange);
    return () => {
      window.removeEventListener(RUNTIME_CHANGE_EVENT, onRuntimeChange);
    };
  }, [activeId]);

  const handleSelectRuntime = (id: IntegrationRuntimeId): void => {
    setActiveId(id);
    setCopied(false);
    document.documentElement.dataset.woRuntime = id;
    window.dispatchEvent(
      new CustomEvent<IntegrationRuntimeId>(RUNTIME_CHANGE_EVENT, {
        detail: id,
      }),
    );
  };

  const handleCopyInstall = (): void => {
    void navigator.clipboard.writeText(snippet.installCmd).then(() => {
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    });
  };

  return (
    <section id="top" className="relative z-10 w-full">
      {/* Halftone wasmoffice centerpiece + previous title demoted to primary subtitle */}
      <div className="relative z-10 mx-auto flex w-full max-w-[1040px] flex-col items-center px-5 pt-[16px] pb-[20px] text-center min-[810px]:pt-[22px] min-[810px]:pb-[22px] min-[1440px]:pt-[26px] min-[1440px]:pb-[24px]">
        <h1 className="sr-only">wasmoffice — {messages.title}</h1>

        <SpringAppear delay={0.08} fromY={28} className="w-full">
          <HalftoneWordmark text="wasmoffice" variant="hero" />
        </SpringAppear>

        <SpringAppear delay={0.2} fromY={24} className="mt-1 w-full max-w-[820px]">
          <p
            className="landa-h3 m-0 text-center text-[20px] leading-[30px] text-[#f4f7f5f2] min-[810px]:text-[25px] min-[810px]:leading-[34px]"
            style={{
              textShadow:
                "0 2px 18px rgba(1, 9, 7, 0.92), 0 0 8px rgba(1, 9, 7, 0.72)",
            }}
          >
            {messages.title}
          </p>
          <p
            className="landa-body m-0 mt-2 text-[#f4f7f5b3] min-[810px]:text-[15px]"
            style={{
              textShadow:
                "0 2px 18px rgba(1, 9, 7, 0.92), 0 0 8px rgba(1, 9, 7, 0.72)",
            }}
          >
            {messages.subtitle}
          </p>
        </SpringAppear>

        <SpringAppear
          delay={0.32}
          fromY={20}
          className="mt-5 flex items-center justify-center"
        >
          <OrbitGlowButton
            label={messages.primaryCta}
            href={docsHref(locale, "get-started")}
          />
        </SpringAppear>

        <SpringAppear
          delay={0.42}
          fromY={16}
          className="mt-4 flex w-full justify-center"
        >
          <div className="w-full max-w-[840px] overflow-hidden rounded-[14px] border border-[#f4f7f51f] bg-[#04120ed1] shadow-[0_14px_40px_rgba(0,0,0,0.45)] backdrop-blur-md">
            {/* Flat ecosystem & CLI channel icon selector */}
            <div
              role="tablist"
              aria-label={messages.installTablistLabel}
              className="flex flex-wrap items-center justify-center gap-1 border-b border-[#f4f7f512] px-2 py-1.5"
            >
              {snippets.map((tab) => {
                const selected = tab.id === activeId;
                return (
                  <button
                    key={tab.id}
                    type="button"
                    role="tab"
                    aria-selected={selected}
                    aria-label={tab.label}
                    title={tab.label}
                    onClick={() => handleSelectRuntime(tab.id)}
                    className={`group inline-flex cursor-pointer items-center justify-center transition-colors ${
                      selected
                        ? "gap-1.5 rounded-[8px] border border-[#69ecbf4d] bg-[#09bc8a22] px-2.5 py-1 text-[11.5px] font-medium whitespace-nowrap text-[#f4f7f5]"
                        : "h-[28px] w-[28px] rounded-[7px] border border-transparent text-[#f4f7f5cc] hover:bg-[#f4f7f514] hover:text-[#ffffff]"
                    }`}
                  >
                    <LanguageIcon
                      id={tab.id}
                      active={selected}
                      className="h-3.5 w-3.5 shrink-0"
                    />
                    {selected ? <span>{tab.label}</span> : null}
                  </button>
                );
              })}
            </div>

            {/* Click-to-copy install command */}
            <button
              type="button"
              onClick={handleCopyInstall}
              title={snippet.installCmd}
              className="group flex w-full cursor-pointer items-center justify-between gap-3 px-4 py-2 text-left font-mono text-[12.5px] text-[#d8f7ec] transition-colors hover:bg-[#09bc8a0a]"
            >
              <span className="flex min-w-0 flex-1 items-center gap-2">
                {snippet.installPrefix ? (
                  <span className="shrink-0 rounded border border-[#69ecbf33] bg-[#09bc8a14] px-1.5 py-0.5 text-[10px] leading-none text-[#69ecbf]">
                    {snippet.installPrefix}
                  </span>
                ) : (
                  <span className="shrink-0 select-none text-[#69ecbf]" aria-hidden="true">
                    $
                  </span>
                )}
                <span className="min-w-0 truncate">{snippet.installCmd}</span>
              </span>
              <span className="inline-flex shrink-0 items-center gap-1 font-sans text-[11px] text-[#f4f7f580] transition-colors group-hover:text-[#69ecbf]">
                {copied ? (
                  <>
                    <CheckIcon className="h-3.5 w-3.5 text-[#69ecbf]" />
                    <span className="text-[#69ecbf]">{messages.copiedLabel}</span>
                  </>
                ) : (
                  <CopyIcon className="h-3.5 w-3.5" />
                )}
              </span>
            </button>
          </div>
        </SpringAppear>
      </div>
    </section>
  );
}
