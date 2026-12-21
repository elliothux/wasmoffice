import { useEffect, useRef, useState } from "react";
import {
  docsHref,
  examplesHref,
  homeHref,
  isLocale,
  localePath,
  persistLocale,
  type Locale,
} from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";

interface SiteHeaderProps {
  locale: Locale;
  messages: HomeMessages["nav"];
  activeRoute?: "home" | "examples" | "docs";
  compact?: boolean;
}

function GlobeIcon({ className = "h-3.5 w-3.5 shrink-0" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={1.75}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <circle cx="12" cy="12" r="9" />
      <path d="M3 12h18" />
      <path d="M12 3a14 14 0 0 1 0 18" />
      <path d="M12 3a14 14 0 0 0 0 18" />
    </svg>
  );
}

function ChevronDownIcon({ className = "h-3 w-3 shrink-0" }: { className?: string }) {
  return (
    <svg
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth={2}
      strokeLinecap="round"
      strokeLinejoin="round"
      className={className}
      aria-hidden="true"
    >
      <path d="M6 9l6 6 6-6" />
    </svg>
  );
}

function LocaleSwitcher({
  currentLocale,
  messages,
  compact = false,
}: {
  currentLocale: Locale;
  messages: HomeMessages["nav"];
  compact?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const rootRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (event: PointerEvent): void => {
      if (rootRef.current && !rootRef.current.contains(event.target as Node)) {
        setOpen(false);
      }
    };
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.key === "Escape") setOpen(false);
    };
    document.addEventListener("pointerdown", onPointerDown);
    document.addEventListener("keydown", onKeyDown);
    return () => {
      document.removeEventListener("pointerdown", onPointerDown);
      document.removeEventListener("keydown", onKeyDown);
    };
  }, [open]);

  return (
    <div ref={rootRef} className="relative">
      <button
        type="button"
        aria-label={messages.languageLabel}
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={() => setOpen((prev) => !prev)}
        className={`inline-flex cursor-pointer items-center justify-center gap-1.5 rounded-full border border-[#f4f7f524] bg-[#01090785] text-[#f4f7f5e6] backdrop-blur-md transition-colors duration-200 hover:border-[#69ecbf52] hover:bg-[#09bc8a14] hover:text-[#69ecbf] ${
          compact ? "h-[30px] px-3 text-[12px]" : "h-[38px] px-3.5 text-[13px]"
        }`}
      >
        <GlobeIcon className={compact ? "h-3.5 w-3.5" : "h-4 w-4"} />
        <span className="font-medium whitespace-nowrap">{messages.currentLocale}</span>
        <ChevronDownIcon
          className={`h-3 w-3 transition-transform duration-200 ${open ? "rotate-180" : ""}`}
        />
      </button>

      {open ? (
        <div
          role="menu"
          aria-label={messages.languageLabel}
          className="absolute right-0 z-50 mt-2 min-w-[144px] overflow-hidden rounded-[12px] border border-[#f4f7f51f] bg-[#04100df2] p-1.5 shadow-[0_18px_44px_rgba(0,0,0,0.55)] backdrop-blur-xl"
        >
          {messages.locales.map((locale) => (
            <button
              key={locale.code}
              type="button"
              role="menuitemradio"
              aria-checked={Boolean(locale.active)}
              onClick={() => {
                setOpen(false);
                if (!isLocale(locale.code)) return;
                persistLocale(locale.code);
                if (locale.code === currentLocale) return;
                const nextPath = localePath(locale.code, window.location.pathname);
                window.location.assign(
                  `${nextPath}${window.location.search}${window.location.hash}`,
                );
              }}
              className={`flex w-full cursor-pointer items-center justify-between gap-3 rounded-[8px] px-3 py-1.5 text-left text-[13px] transition-colors ${
                locale.active
                  ? "bg-[#09bc8a1f] font-medium text-[#69ecbf]"
                  : "text-[#f4f7f5d9] hover:bg-[#f4f7f50f] hover:text-[#ffffff]"
              }`}
            >
              <span>{locale.label}</span>
              {locale.active ? (
                <span
                  className="h-1.5 w-1.5 shrink-0 rounded-full bg-[#69ecbf]"
                  aria-hidden="true"
                />
              ) : null}
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}

export function SiteHeader({
  locale,
  messages,
  activeRoute = "home",
  compact = false,
}: SiteHeaderProps) {
  const [menuOpen, setMenuOpen] = useState(false);

  const navItems: readonly { label: string; href: string; active?: boolean }[] = [
    {
      label: messages.examples,
      href: examplesHref(locale),
      active: activeRoute === "examples",
    },
    {
      label: messages.docs,
      href: docsHref(locale),
      active: activeRoute === "docs",
    },
    { label: messages.github, href: "https://github.com/elliothux/wasmoffice" },
  ];

  if (compact) {
    return (
      <header className="relative z-40 flex h-[48px] w-full shrink-0 items-center justify-between border-b border-[#f4f7f514] bg-[#010907e6] px-4 backdrop-blur-md">
        <div className="flex items-center gap-6">
          <a
            href={homeHref(locale)}
            className="inline-flex items-center gap-2 text-[15px] font-medium tracking-[-0.02em] text-[#f4f7f5]"
          >
            <img
              src="/brand/logo-mark.svg"
              alt=""
              aria-hidden="true"
              className="h-5 w-5 shrink-0"
              width={20}
              height={20}
            />
            <span>wasmoffice</span>
          </a>

          <nav aria-label={messages.ariaLabel} className="hidden items-center gap-1 min-[640px]:flex">
            {navItems.map((item) => {
              const external = item.href.startsWith("http");
              return (
                <a
                  key={item.label}
                  href={item.href}
                  target={external ? "_blank" : undefined}
                  rel={external ? "noreferrer" : undefined}
                  className={`rounded-md px-3 py-1.5 text-[13px] transition-colors ${
                    item.active
                      ? "bg-[#69ecbf14] text-[#69ecbf]"
                      : "text-[#f4f7f5b8] hover:text-[#f4f7f5]"
                  }`}
                >
                  {item.label}
                </a>
              );
            })}
          </nav>
        </div>

        <LocaleSwitcher currentLocale={locale} messages={messages} compact />
      </header>
    );
  }

  return (
    <header className="relative z-50 w-full">
      {/* Desktop */}
      <div className="mx-auto hidden h-[72px] max-w-[1440px] items-center justify-between px-8 min-[1024px]:flex min-[1440px]:h-[80px] min-[1440px]:px-12">
        <a
          href={homeHref(locale)}
          className="inline-flex items-center gap-2.5 text-[17px] font-medium tracking-[-0.02em] text-[#f4f7f5]"
        >
          <img
            src="/brand/logo-mark.svg"
            alt=""
            aria-hidden="true"
            className="h-6 w-6 shrink-0"
            width={24}
            height={24}
          />
          <span>wasmoffice</span>
        </a>

        <nav
          aria-label={messages.ariaLabel}
          className="flex h-[42px] items-center gap-1 rounded-full border border-[#f4f7f51a] bg-[#0109077a] px-1.5 backdrop-blur-md"
        >
          {navItems.map((item) => {
            const external = item.href.startsWith("http");
            return (
              <a
                key={item.label}
                href={item.href}
                target={external ? "_blank" : undefined}
                rel={external ? "noreferrer" : undefined}
                className={`rounded-full px-4 py-1.5 text-[13px] transition-colors duration-200 ${
                  item.active
                    ? "bg-[#69ecbf14] text-[#69ecbf]"
                    : "text-[#f4f7f5d9] hover:text-[#69ecbf]"
                }`}
              >
                {item.label}
              </a>
            );
          })}
        </nav>

        <LocaleSwitcher currentLocale={locale} messages={messages} />
      </div>

      {/* Mobile & Tablet */}
      <div className="relative flex h-[62px] w-full items-center justify-between px-5 min-[1024px]:hidden">
        <a
          href={homeHref(locale)}
          className="inline-flex items-center gap-2 text-[16px] font-medium tracking-[-0.02em] text-[#f4f7f5]"
        >
          <img
            src="/brand/logo-mark.svg"
            alt=""
            aria-hidden="true"
            className="h-6 w-6 shrink-0"
            width={24}
            height={24}
          />
          <span>wasmoffice</span>
        </a>

        <div className="flex items-center gap-2">
          <LocaleSwitcher currentLocale={locale} messages={messages} compact />

          <button
            type="button"
            aria-label={menuOpen ? messages.menuClose : messages.menuOpen}
            aria-expanded={menuOpen}
            onClick={() => setMenuOpen((prev) => !prev)}
            className="relative flex h-9 w-9 cursor-pointer items-center justify-center rounded-full border border-[#f4f7f51f] bg-[#0109077a] backdrop-blur-md"
          >
            <span
              className="absolute h-[1.5px] w-4 rounded-full transition-all duration-300"
              style={{
                backgroundColor: menuOpen ? "#69ecbf" : "#f4f7f5",
                transform: menuOpen ? "rotate(45deg)" : "translateY(-3px)",
              }}
            />
            <span
              className="absolute h-[1.5px] w-4 rounded-full transition-all duration-300"
              style={{
                backgroundColor: menuOpen ? "#69ecbf" : "#f4f7f5",
                transform: menuOpen ? "rotate(-45deg)" : "translateY(3px)",
              }}
            />
          </button>
        </div>

        {menuOpen ? (
          <nav
            aria-label={messages.ariaLabel}
            className="absolute top-[62px] right-0 left-0 z-50 flex flex-col gap-2.5 border-b border-[#f4f7f51f] bg-[#010907f2] px-5 pt-4 pb-6 backdrop-blur-xl"
          >
            {navItems.map((item) => {
              const external = item.href.startsWith("http");
              return (
                <a
                  key={item.label}
                  href={item.href}
                  target={external ? "_blank" : undefined}
                  rel={external ? "noreferrer" : undefined}
                  onClick={() => setMenuOpen(false)}
                  className="flex h-[42px] w-full items-center justify-center rounded-full border border-[#f4f7f51a] bg-[#f4f7f505] text-[14px] text-[#f4f7f5e0]"
                >
                  {item.label}
                </a>
              );
            })}
          </nav>
        ) : null}
      </div>
    </header>
  );
}
