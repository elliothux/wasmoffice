import { useEffect, useState } from "react";
import type { HomeMessages, IntegrationRuntimeId } from "../../i18n/types";
import { CodeBlock } from "../code/CodeBlock";
import { CheckIcon, CopyIcon } from "../icons";
import { LanguageIcon } from "../icons/LanguageIcons";
import { FadeIn } from "../motion/FadeIn";
import { RUNTIME_CHANGE_EVENT } from "./HeroSection";

interface IntegrationSectionProps {
  messages: HomeMessages["integration"];
}

export function IntegrationSection({ messages }: IntegrationSectionProps) {
  const [activeId, setActiveId] = useState<IntegrationRuntimeId>("react");
  const [copiedCode, setCopiedCode] = useState(false);
  const [copiedInstall, setCopiedInstall] = useState(false);

  const snippet =
    messages.snippets.find((s) => s.id === activeId) ?? messages.snippets[0]!;

  useEffect(() => {
    const saved = document.documentElement.dataset.woRuntime;
    const matched = saved
      ? messages.snippets.find((s) => s.id === saved)
      : undefined;
    if (matched && matched.id !== activeId) {
      setActiveId(matched.id);
    }
    const onRuntimeChange = (event: Event): void => {
      const custom = event as CustomEvent<IntegrationRuntimeId>;
      if (custom.detail && custom.detail !== activeId) {
        setActiveId(custom.detail);
        setCopiedCode(false);
        setCopiedInstall(false);
      }
    };
    window.addEventListener(RUNTIME_CHANGE_EVENT, onRuntimeChange);
    return () => {
      window.removeEventListener(RUNTIME_CHANGE_EVENT, onRuntimeChange);
    };
  }, [activeId, messages.snippets]);

  const handleSelectTab = (id: IntegrationRuntimeId): void => {
    setActiveId(id);
    setCopiedCode(false);
    setCopiedInstall(false);
    document.documentElement.dataset.woRuntime = id;
    window.dispatchEvent(
      new CustomEvent<IntegrationRuntimeId>(RUNTIME_CHANGE_EVENT, {
        detail: id,
      }),
    );
  };

  const handleCopyCode = (): void => {
    void navigator.clipboard.writeText(snippet.code).then(() => {
      setCopiedCode(true);
      window.setTimeout(() => setCopiedCode(false), 1800);
    });
  };

  const handleCopyInstall = (): void => {
    void navigator.clipboard.writeText(snippet.installCmd).then(() => {
      setCopiedInstall(true);
      window.setTimeout(() => setCopiedInstall(false), 1800);
    });
  };

  return (
    <section
      id="integration"
      className="relative z-10 mx-auto w-full max-w-[1280px] px-5 py-[88px] min-[810px]:px-8 min-[1440px]:py-[112px]"
    >
      <div className="grid grid-cols-1 items-center gap-12 min-[1024px]:grid-cols-12 min-[1024px]:gap-14">
        {/* Left: ultra-concise developer value props */}
        <FadeIn className="flex flex-col min-[1024px]:col-span-5">
          <h2 className="landa-h2 whitespace-pre-line">{messages.heading}</h2>
          <p className="landa-body-lg mt-4 text-[#f4f7f5a3]">
            {messages.subheading}
          </p>

          <div className="mt-8 flex flex-col gap-5 border-t border-[#f4f7f514] pt-7">
            {messages.highlights.map((item) => (
              <div key={item.title} className="flex items-start gap-3">
                <span
                  className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-[#69ecbf]"
                  aria-hidden="true"
                />
                <div>
                  <h3 className="text-[15px] font-medium text-[#f4f7f5]">
                    {item.title}
                  </h3>
                  <p className="mt-1 text-[14px] leading-[22px] text-[#f4f7f58f]">
                    {item.description}
                  </p>
                </div>
              </div>
            ))}
          </div>
        </FadeIn>

        {/* Right: Obsidian IDE-grade multi-language code card */}
        <FadeIn delay={0.1} className="min-[1024px]:col-span-7">
          <div
            className="overflow-hidden rounded-[16px] border border-[#69ecbf24] bg-[#040c0a]"
            style={{
              boxShadow:
                "0 28px 80px rgba(0, 0, 0, 0.55), inset 0 1px 0 rgba(105, 236, 191, 0.16)",
            }}
          >
            {/* Tier 1: All-language & CLI channel tab bar with brand icons */}
            <div className="border-b border-[#f4f7f512] bg-[#04120e] px-3.5 py-3">
              <div
                className="flex flex-wrap items-center gap-1.5"
                role="tablist"
                aria-label={messages.tablistLabel}
              >
                {messages.snippets.map((tab) => {
                  const selected = tab.id === activeId;
                  return (
                    <button
                      key={tab.id}
                      type="button"
                      role="tab"
                      aria-selected={selected}
                      onClick={() => handleSelectTab(tab.id)}
                      className={`group inline-flex cursor-pointer items-center gap-1.5 rounded-[8px] border px-2.5 py-1.5 text-[12px] font-medium whitespace-nowrap transition-colors ${
                        selected
                          ? "border-[#69ecbf4d] bg-[#09bc8a1f] text-[#f4f7f5]"
                          : "border-transparent text-[#f4f7f5cc] hover:border-[#f4f7f524] hover:bg-[#f4f7f50f] hover:text-[#ffffff]"
                      }`}
                    >
                      <LanguageIcon id={tab.id} active={selected} className="h-3.5 w-3.5 shrink-0" />
                      <span>{tab.label}</span>
                    </button>
                  );
                })}
              </div>
            </div>

            {/* Tier 2: Install command & file actions */}
            <div className="flex items-center justify-between gap-3 border-b border-[#f4f7f50f] bg-[#020a08] px-4 py-2.5 font-mono text-[12px] min-[810px]:px-5">
              <div className="flex min-w-0 flex-1 items-center gap-2">
                {snippet.installPrefix ? (
                  <span className="shrink-0 rounded border border-[#69ecbf33] bg-[#09bc8a14] px-1.5 py-0.5 text-[10px] leading-none text-[#69ecbf]">
                    {snippet.installPrefix}
                  </span>
                ) : (
                  <span className="shrink-0 text-[#69ecbf]" aria-hidden="true">
                    $
                  </span>
                )}
                <button
                  type="button"
                  onClick={handleCopyInstall}
                  title={messages.copyInstallTitle}
                  className="wo-scroll min-w-0 cursor-pointer truncate text-left text-[#d8f7ec] transition-colors hover:text-[#69ecbf]"
                >
                  {copiedInstall ? messages.copiedLabel : snippet.installCmd}
                </button>
              </div>

              <div className="flex shrink-0 items-center">
                <button
                  type="button"
                  onClick={handleCopyCode}
                  className="inline-flex cursor-pointer items-center gap-1.5 rounded-full border border-[#f4f7f51a] px-2.5 py-1 font-sans text-[11px] text-[#f4f7f5b8] transition-colors hover:border-[#69ecbf42] hover:text-[#69ecbf]"
                >
                  {copiedCode ? (
                    <CheckIcon className="h-3 w-3 text-[#69ecbf]" />
                  ) : (
                    <CopyIcon className="h-3 w-3" />
                  )}
                  <span>
                    {copiedCode ? messages.copiedLabel : messages.copyLabel}
                  </span>
                </button>
              </div>
            </div>

            {/* Highlighted Code */}
            <div className="min-h-[268px] p-5 min-[810px]:p-6">
              <CodeBlock
                code={snippet.code}
                language={snippet.language}
                showLineNumbers
              />
            </div>
          </div>
        </FadeIn>
      </div>
    </section>
  );
}
