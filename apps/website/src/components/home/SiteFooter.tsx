import { homeHref, type Locale } from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";

interface SiteFooterProps {
  locale: Locale;
  messages: HomeMessages["footer"];
}

export function SiteFooter({ locale, messages }: SiteFooterProps) {
  return (
    <footer className="relative z-10 w-full border-t border-[#f4f7f514] px-6 pt-14 pb-10 min-[810px]:px-12">
      <div className="mx-auto max-w-[1280px]">
        <div className="flex flex-col justify-between gap-10 min-[900px]:flex-row min-[900px]:items-start">
          <div className="flex flex-col gap-3">
            <a
              href={homeHref(locale)}
              className="inline-flex items-center gap-2.5 text-[18px] font-medium tracking-[-0.02em] text-[#f4f7f5]"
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
            <p className="landa-body m-0 max-w-[260px] text-[#f4f7f580]">
              {messages.tagline}
            </p>
          </div>

          <div className="grid grid-cols-2 gap-10 min-[640px]:grid-cols-3 min-[900px]:gap-16">
            {messages.columns.map((col) => (
              <div key={col.title} className="flex flex-col gap-3">
                <h3 className="m-0 text-[12px] font-medium tracking-[0.04em] text-[#f4f7f566] uppercase">
                  {col.title}
                </h3>
                <ul className="m-0 flex list-none flex-col gap-2 p-0">
                  {col.links.map((link) => {
                    const external = link.href.startsWith("http");
                    return (
                      <li key={link.label}>
                        <a
                          href={link.href}
                          target={external ? "_blank" : undefined}
                          rel={external ? "noreferrer" : undefined}
                          className="landa-body landa-link text-[#f4f7f5a3]"
                        >
                          {link.label}
                        </a>
                      </li>
                    );
                  })}
                </ul>
              </div>
            ))}
          </div>
        </div>

        <div className="mt-12 border-t border-[#f4f7f50f] pt-6">
          <p className="landa-caption m-0 text-[#f4f7f566]">
            {messages.copyright}
          </p>
        </div>
      </div>
    </footer>
  );
}
