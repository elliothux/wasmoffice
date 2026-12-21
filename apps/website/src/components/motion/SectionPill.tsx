import { ScrambleText } from "./ScrambleText";

interface SectionPillProps {
  text: string;
  trigger?: "inView" | "appear";
  className?: string;
}

export function SectionPill({
  text,
  trigger = "inView",
  className = "",
}: SectionPillProps) {
  return (
    <span
      className={`landa-mono-pill inline-flex h-[28px] items-center justify-center rounded-full border border-[#69ecbf1f] bg-[#cffce705] px-[14px] py-[6px] text-[#09bc8af5] ${className}`}
      style={{
        backdropFilter: "blur(6px)",
        WebkitBackdropFilter: "blur(6px)",
      }}
    >
      <ScrambleText
        text={text}
        trigger={trigger}
        scrambledLetters={6}
        speed={80}
        scrambledColor="#69ecbf"
      />
    </span>
  );
}
