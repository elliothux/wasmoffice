import { useRef, useState } from "react";
import type { HomeMessages } from "../../i18n/types";
import { FormatIcon } from "../icons";
import { FormatIsoCanvas } from "../isometric/FormatIsoCanvas";
import { FadeIn } from "../motion/FadeIn";
import { ShimmerDotCanvas } from "../motion/ShimmerDotCanvas";

interface FormatsBentoSectionProps {
  messages: HomeMessages["formats"];
}

type FormatItem = HomeMessages["formats"]["items"][number];

function FormatIsoCard({
  item,
  isoLabelSuffix,
}: {
  item: FormatItem;
  isoLabelSuffix: string;
}) {
  const [isHovered, setIsHovered] = useState(false);
  const pointerRef = useRef<{ x: number; y: number }>({ x: 0, y: 0 });

  const handlePointerMove = (e: React.PointerEvent<HTMLAnchorElement>): void => {
    const rect = e.currentTarget.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0) return;
    const px = ((e.clientX - rect.left) / rect.width) * 100;
    const py = ((e.clientY - rect.top) / rect.height) * 100;
    e.currentTarget.style.setProperty("--mx", `${px.toFixed(1)}%`);
    e.currentTarget.style.setProperty("--my", `${py.toFixed(1)}%`);
    pointerRef.current.x = Math.max(-1, Math.min(1, px / 50 - 1));
    pointerRef.current.y = Math.max(-1, Math.min(1, py / 50 - 1));
  };

  const handlePointerEnter = (): void => {
    setIsHovered(true);
  };

  const handlePointerLeave = (): void => {
    setIsHovered(false);
    pointerRef.current.x = 0;
    pointerRef.current.y = 0;
  };

  return (
    <a
      href={item.examplePath}
      onPointerEnter={handlePointerEnter}
      onPointerMove={handlePointerMove}
      onPointerLeave={handlePointerLeave}
      className="group relative flex h-full flex-col justify-between overflow-hidden rounded-[16px] border border-[#f4f7f51a] bg-[#080d0b] p-6 transition-all duration-300"
      style={{
        borderColor: isHovered ? `${item.accentColor}59` : undefined,
      }}
    >
      {/* Landa-style Perlin noise pixel-dot background with lively hover counter-shimmer */}
      <div aria-hidden="true" className="pointer-events-none absolute inset-0 overflow-hidden">
        <ShimmerDotCanvas
          color={item.accentColor}
          size={2}
          gap={4}
          speed={26}
          className="h-full w-full opacity-55 transition-opacity duration-500 group-hover:opacity-90"
        />
        <ShimmerDotCanvas
          color={item.accentColor}
          size={2}
          gap={4}
          speed={64}
          reverse
          className="absolute inset-0 h-full w-full opacity-0 transition-opacity duration-400 group-hover:opacity-75"
        />
        {/* Soft colored ambient wash from top matching reference bento */}
        <div
          className="absolute inset-0 opacity-75 transition-opacity duration-500 group-hover:opacity-100"
          style={{
            background: `radial-gradient(62% 55% at 50% 10%, ${item.accentColor}30 0%, rgba(8, 13, 11, 0) 76%)`,
          }}
        />
        {/* Pointer-following subtle hover spotlight */}
        <div
          className="absolute inset-0 opacity-0 transition-opacity duration-300 group-hover:opacity-100"
          style={{
            background: `radial-gradient(240px circle at var(--mx, 50%) var(--my, 35%), ${item.accentColor}28 0%, rgba(8, 13, 11, 0) 72%)`,
          }}
        />
        {/* Bottom dark readability vignette */}
        <div
          className="absolute inset-0"
          style={{
            background:
              "linear-gradient(180deg, rgba(8, 13, 11, 0.08) 0%, rgba(8, 13, 11, 0.44) 56%, rgba(8, 13, 11, 0.96) 80%, #080d0b 100%)",
          }}
        />
      </div>

      {/* Borderless 2.5D interactive isometric SVG stage */}
      <div className="relative z-10 h-[220px] w-full">
        <FormatIsoCanvas
          formatId={item.id}
          accent={item.accentColor}
          label={`${item.ext === item.name ? item.ext : `${item.ext} ${item.name}`} ${isoLabelSuffix}`}
          isHovered={isHovered}
          pointerRef={pointerRef}
        />
      </div>

      {/* Card footer — icon, title, tagline (no arrow icon) */}
      <div className="relative z-10 mt-4">
        <div className="flex items-center gap-2.5">
          <FormatIcon
            format={item.id}
            color={item.accentColor}
            className="h-[18px] w-[18px] shrink-0"
          />
          <h3 className="text-[19px] font-medium tracking-[-0.015em] text-[#f4f7f5] transition-colors group-hover:text-[#69ecbf]">
            {item.ext === item.name ? item.ext : `${item.ext} ${item.name}`}
          </h3>
        </div>
        <p className="mt-1.5 text-[14px] text-[#f4f7f5a3]">{item.tagline}</p>
      </div>
    </a>
  );
}

export function FormatsBentoSection({ messages }: FormatsBentoSectionProps) {
  return (
    <section
      id="formats"
      className="relative z-10 mx-auto w-full max-w-[1280px] px-5 py-[56px] min-[810px]:px-8 min-[1440px]:py-[80px]"
    >
      <FadeIn className="mb-10">
        <h2 className="landa-h2">{messages.heading}</h2>
      </FadeIn>

      <div className="grid grid-cols-1 gap-5 min-[768px]:grid-cols-2">
        {messages.items.map((item, idx) => (
          <FadeIn key={item.id} delay={idx * 0.05}>
            <FormatIsoCard item={item} isoLabelSuffix={messages.isoLabelSuffix} />
          </FadeIn>
        ))}
      </div>
    </section>
  );
}
