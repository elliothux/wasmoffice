import type { HomeMessages } from "../../i18n/types";
import { FeatureIcon } from "../icons/FeatureIcons";
import { FadeIn } from "../motion/FadeIn";

interface FeaturesSectionProps {
  messages: HomeMessages["features"];
}

export function FeaturesSection({ messages }: FeaturesSectionProps) {
  return (
    <section
      id="features"
      className="relative z-10 mx-auto w-full max-w-[1280px] px-5 py-[64px] min-[810px]:px-8 min-[1440px]:py-[92px]"
    >
      <FadeIn className="mx-auto mb-12 max-w-[680px] text-center">
        <h2 className="landa-h2">{messages.heading}</h2>
        <p className="landa-body-lg mt-3.5 text-[#f4f7f594]">
          {messages.subheading}
        </p>
      </FadeIn>

      <div className="grid grid-cols-1 gap-4 min-[640px]:grid-cols-2 min-[1024px]:grid-cols-3">
        {messages.items.map((item, idx) => (
          <FadeIn key={item.id} delay={(idx % 3) * 0.04} className="h-full">
            <article className="group relative flex h-full flex-col overflow-hidden rounded-[14px] border border-[#f4f7f514] bg-[#080d0b] p-5 transition-all duration-300 hover:border-[#69ecbf38] hover:bg-[#0a1411]">
              <div
                aria-hidden="true"
                className="pointer-events-none absolute inset-0 opacity-0 transition-opacity duration-500 group-hover:opacity-100"
                style={{
                  background: `radial-gradient(65% 80% at 10% 0%, ${item.accentColor}16 0%, rgba(10, 20, 17, 0) 68%)`,
                }}
              />
              <div className="relative flex items-center gap-2.5">
                <FeatureIcon
                  id={item.id}
                  color={item.accentColor}
                  className="h-[18px] w-[18px] shrink-0"
                />
                <h3 className="text-[15.5px] font-medium tracking-[-0.01em] text-[#f4f7f5]">
                  {item.title}
                </h3>
                {item.wip ? (
                  <span className="ml-auto shrink-0 rounded-full border border-[#f59e0b3d] bg-[#f59e0b14] px-2 py-0.5 font-mono text-[10px] font-medium tracking-[0.06em] text-[#fbbf24]">
                    WIP
                  </span>
                ) : null}
              </div>
              <p className="relative mt-2.5 text-[13.5px] leading-[22px] text-[#f4f7f58f]">
                {item.description}
              </p>
            </article>
          </FadeIn>
        ))}
      </div>
    </section>
  );
}
