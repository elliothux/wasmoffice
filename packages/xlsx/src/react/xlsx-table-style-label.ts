import { messages } from "@open-document/ui/messages";

const families = [
  ["TableStyleLight", 21, "tableStyleLight"],
  ["TableStyleMedium", 28, "tableStyleMedium"],
  ["TableStyleDark", 11, "tableStyleDark"],
] as const;

export function tableStyleLabel(name: string, locale: string): string {
  const family = families.find(([prefix]) => name.startsWith(prefix));
  if (!family) return name;
  const [prefix, count, key] = family;
  const suffix = name.slice(prefix.length);
  const index = Number(suffix);
  if (
    !Number.isInteger(index) ||
    index < 1 ||
    index > count ||
    String(index) !== suffix
  )
    return name;
  const t = messages(
    locale.toLowerCase().split("-")[0] === "zh" ? "zh-CN" : "en-US",
  );
  return `${t[key]} ${suffix}`;
}
