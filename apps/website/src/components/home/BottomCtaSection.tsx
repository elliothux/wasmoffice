import { docsHref, examplesHref, type Locale } from "../../i18n/config";
import type { HomeMessages } from "../../i18n/types";
import { ArrowUpRightIcon } from "../icons";
import { EmeraldArcCanvas } from "../motion/EmeraldArcCanvas";
import { FadeIn } from "../motion/FadeIn";
import { OrbitGlowButton } from "../motion/OrbitGlowButton";

interface BottomCtaSectionProps {
  locale: Locale;
  messages: HomeMessages["cta"];
}

export function BottomCtaSection({ locale, messages }: BottomCtaSectionProps) {
  return (
    <section className="relative z-10 w-full overflow-hidden bg-[#010907] pt-[112px] pb-[112px] min-[1440px]:pt-[144px] min-[1440px]:pb-[138px]">
      {/* Inverted emerald dome image glow — mix-blend-mode: screen on outermost layer dissolves #000000 into #010907 */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-0 z-0 overflow-hidden"
        style={{
          mixBlendMode: "screen",
          maskImage:
            "linear-gradient(90deg, rgba(0,0,0,0) 0%, #000 18%, #000 82%, rgba(0,0,0,0) 100%)",
          WebkitMaskImage:
            "linear-gradient(90deg, rgba(0,0,0,0) 0%, #000 18%, #000 82%, rgba(0,0,0,0) 100%)",
        }}
      >
        <div
          className="absolute inset-x-0 bottom-[-12px] flex justify-center"
          style={{
            maskImage:
              "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 32%, #000 92%, rgba(0,0,0,0) 100%)",
            WebkitMaskImage:
              "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 32%, #000 92%, rgba(0,0,0,0) 100%)",
          }}
        >
          <img
            src="/images/cta-dome.webp"
            alt=""
            loading="lazy"
            decoding="async"
            className="h-auto w-full max-w-[1440px] object-contain opacity-90"
          />
        </div>
      </div>

      {/* Real-time 60fps sweeping emerald halftone dot arc */}
      <div
        aria-hidden="true"
        className="pointer-events-none absolute inset-x-0 bottom-0 z-[1] h-[400px] min-[810px]:h-[460px] min-[1440px]:h-[500px]"
        style={{
          maskImage:
            "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 24%, #000 92%, rgba(0,0,0,0) 100%)",
          WebkitMaskImage:
            "linear-gradient(180deg, rgba(0,0,0,0) 0%, #000 24%, #000 92%, rgba(0,0,0,0) 100%)",
        }}
      >
        <EmeraldArcCanvas />
      </div>

      <div className="relative z-10 mx-auto flex max-w-[920px] flex-col items-center px-5 text-center">
        <FadeIn className="flex flex-col items-center text-center">
          <h2 className="landa-h2 max-w-[700px] text-center">
            <span className="landa-text-gradient">{messages.heading}</span>
          </h2>
          <p className="landa-body-lg m-0 mt-4 max-w-[600px] text-[#f4f7f599]">
            {messages.subheading}
          </p>
          <div className="mt-9 flex flex-wrap items-center justify-center gap-3.5">
            <OrbitGlowButton
              label={messages.primaryLabel}
              href={docsHref(locale, "get-started")}
            />
            <a
              href={examplesHref(locale)}
              className="inline-flex h-[44px] items-center justify-center gap-1.5 rounded-full border border-[#f4f7f524] bg-[#01090799] px-6 text-[14px] font-medium text-[#f4f7f5] backdrop-blur-md transition-colors hover:border-[#69ecbf52] hover:text-[#69ecbf]"
            >
              <span>{messages.secondaryLabel}</span>
              <ArrowUpRightIcon className="h-4 w-4" />
            </a>
          </div>
        </FadeIn>
      </div>
    </section>
  );
}
