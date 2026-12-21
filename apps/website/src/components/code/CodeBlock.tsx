import { Fragment, useMemo } from "react";

interface CodeBlockProps {
  code: string;
  language?: string;
  showLineNumbers?: boolean;
  className?: string;
}

type TokenKind =
  | "keyword"
  | "string"
  | "comment"
  | "type"
  | "number"
  | "punct"
  | "plain";

interface Token {
  kind: TokenKind;
  value: string;
}

const TOKEN_COLORS: Record<TokenKind, string> = {
  keyword: "#69ecbf",
  string: "#a7f3d0",
  comment: "rgba(244, 247, 245, 0.34)",
  type: "#7dd3fc",
  number: "#fbbf24",
  punct: "rgba(244, 247, 245, 0.52)",
  plain: "#e6f3ee",
};

const CODE_KEYWORDS = new Set([
  "import",
  "export",
  "from",
  "const",
  "let",
  "var",
  "async",
  "await",
  "return",
  "function",
  "func",
  "fn",
  "def",
  "defmodule",
  "type",
  "interface",
  "class",
  "new",
  "if",
  "else",
  "for",
  "of",
  "in",
  "try",
  "finally",
  "catch",
  "throw",
  "true",
  "false",
  "null",
  "undefined",
  "nil",
  "default",
  "as",
  "with",
  "use",
  "using",
  "pub",
  "mut",
  "package",
  "defer",
  "final",
  "void",
  "public",
  "static",
  "do",
  "end",
  "require",
  "alias",
  "Ok",
  "Some",
  "None",
  "self",
  "npm",
  "bun",
  "pnpm",
  "install",
  "add",
  "npx",
  "i",
  "wasmoffice",
]);

type HighlightMode = "code" | "hash-code" | "css" | "json" | "bash";

function inferLanguage(language?: string): HighlightMode {
  const lower = (language ?? "tsx").toLowerCase();
  if (lower === "css") return "css";
  if (lower === "json") return "json";
  if (lower === "bash" || lower === "sh" || lower === "shell") return "bash";
  if (lower === "python" || lower === "py" || lower === "ruby" || lower === "rb" || lower === "elixir" || lower === "ex" || lower === "exs") {
    return "hash-code";
  }
  return "code";
}

function tokenizeLine(line: string, mode: HighlightMode): Token[] {
  const tokens: Token[] = [];
  let i = 0;
  const len = line.length;

  while (i < len) {
    const ch = line[i] ?? "";
    const next = line[i + 1] ?? "";

    // Line comments (// for C-family, # for Python/Ruby/Elixir/Bash)
    if (
      (mode === "code" && ch === "/" && next === "/") ||
      (mode === "css" && ch === "/" && next === "/") ||
      (mode === "json" && ch === "/" && next === "/") ||
      ((mode === "bash" || mode === "hash-code") && ch === "#")
    ) {
      tokens.push({ kind: "comment", value: line.slice(i) });
      break;
    }

    // Inline block comments /* ... */
    if (ch === "/" && next === "*") {
      const end = line.indexOf("*/", i + 2);
      if (end !== -1) {
        tokens.push({ kind: "comment", value: line.slice(i, end + 2) });
        i = end + 2;
        continue;
      }
      tokens.push({ kind: "comment", value: line.slice(i) });
      break;
    }

    // Rust attributes #[...]
    if (mode === "code" && ch === "#" && next === "[") {
      const end = line.indexOf("]", i + 2);
      const stop = end === -1 ? len : end + 1;
      tokens.push({ kind: "type", value: line.slice(i, stop) });
      i = stop;
      continue;
    }

    // Strings: ', ", `
    if (ch === "'" || ch === '"' || ch === "`") {
      const quote = ch;
      let j = i + 1;
      while (j < len) {
        const cur = line[j];
        if (cur === "\\") {
          j += 2;
          continue;
        }
        if (cur === quote) {
          j += 1;
          break;
        }
        j += 1;
      }
      const value = line.slice(i, j);
      // JSON property keys highlight as cyan/type for visual hierarchy
      const isJsonKey = mode === "json" && /^\s*:/.test(line.slice(j));
      tokens.push({ kind: isJsonKey ? "type" : "string", value });
      i = j;
      continue;
    }

    // Elixir/Ruby atoms (:ok, :client)
    if (mode === "hash-code" && ch === ":" && /[a-zA-Z_]/.test(next)) {
      let j = i + 1;
      while (j < len && /[a-zA-Z0-9_?!]/.test(line[j] ?? "")) j += 1;
      tokens.push({ kind: "number", value: line.slice(i, j) });
      i = j;
      continue;
    }

    // CSS custom property (--wasmoffice-...)
    if (mode === "css" && ch === "-" && next === "-") {
      let j = i + 2;
      while (j < len && /[a-zA-Z0-9_-]/.test(line[j] ?? "")) j += 1;
      tokens.push({ kind: "type", value: line.slice(i, j) });
      i = j;
      continue;
    }

    // CSS hex colors (#09bc8a)
    if (mode === "css" && ch === "#" && /[0-9a-fA-F]/.test(next)) {
      let j = i + 1;
      while (j < len && /[0-9a-fA-F]/.test(line[j] ?? "")) j += 1;
      tokens.push({ kind: "number", value: line.slice(i, j) });
      i = j;
      continue;
    }

    // Numbers
    if (/[0-9]/.test(ch)) {
      let j = i + 1;
      while (j < len && /[0-9._a-zA-Z%]/.test(line[j] ?? "")) j += 1;
      tokens.push({ kind: "number", value: line.slice(i, j) });
      i = j;
      continue;
    }

    // Identifiers, keywords & attributes (@Override)
    if (/[a-zA-Z_$@]/.test(ch)) {
      let j = i + 1;
      while (j < len && /[a-zA-Z0-9_$\/-]/.test(line[j] ?? "")) {
        const c = line[j] ?? "";
        if ((c === "/" || c === "-") && mode !== "bash") break;
        j += 1;
      }
      const word = line.slice(i, j);
      const isCodeMode = mode === "code" || mode === "hash-code";
      if (isCodeMode && CODE_KEYWORDS.has(word)) {
        tokens.push({
          kind:
            word === "true" ||
            word === "false" ||
            word === "null" ||
            word === "undefined" ||
            word === "nil" ||
            word === "None"
              ? "number"
              : "keyword",
          value: word,
        });
      } else if (mode === "bash" && CODE_KEYWORDS.has(word)) {
        tokens.push({ kind: "keyword", value: word });
      } else if (isCodeMode && word.startsWith("@")) {
        tokens.push({ kind: "type", value: word });
      } else if (isCodeMode && /^[A-Z][a-zA-Z0-9]*$/.test(word)) {
        tokens.push({ kind: "type", value: word });
      } else if (mode === "bash" && word.startsWith("@")) {
        tokens.push({ kind: "string", value: word });
      } else if (mode === "css" && /^\s*:/.test(line.slice(j))) {
        tokens.push({ kind: "keyword", value: word });
      } else if (mode === "json" && (word === "true" || word === "false" || word === "null")) {
        tokens.push({ kind: "number", value: word });
      } else {
        tokens.push({ kind: "plain", value: word });
      }
      i = j;
      continue;
    }

    // JSX tag punctuation or operators
    if (/[{}()[\]<>.,;:?!|=+\-*&/%]/.test(ch)) {
      tokens.push({ kind: "punct", value: ch });
      i += 1;
      continue;
    }

    // Whitespace / other
    let j = i + 1;
    while (j < len && /\s/.test(line[j] ?? "")) j += 1;
    tokens.push({ kind: "plain", value: line.slice(i, j) });
    i = j;
  }

  return tokens;
}

export function CodeBlock({
  code,
  language = "tsx",
  showLineNumbers = false,
  className = "",
}: CodeBlockProps) {
  const lines = useMemo(() => {
    const mode = inferLanguage(language);
    let inBlockComment = false;
    return code.split("\n").map((rawLine) => {
      if (inBlockComment) {
        const end = rawLine.indexOf("*/");
        if (end === -1) {
          return [{ kind: "comment" as const, value: rawLine }];
        }
        inBlockComment = false;
        const head: Token = { kind: "comment", value: rawLine.slice(0, end + 2) };
        return [head, ...tokenizeLine(rawLine.slice(end + 2), mode)];
      }
      const start = rawLine.indexOf("/*");
      if (start !== -1 && rawLine.indexOf("*/", start + 2) === -1) {
        inBlockComment = true;
        const tail: Token = { kind: "comment", value: rawLine.slice(start) };
        return [...tokenizeLine(rawLine.slice(0, start), mode), tail];
      }
      return tokenizeLine(rawLine, mode);
    });
  }, [code, language]);

  return (
    <pre
      className={`wo-scroll m-0 overflow-auto text-[13px] leading-[1.72] ${className}`}
      style={{ fontFamily: "var(--font-mono)" }}
    >
      <code className="block min-w-max">
        {lines.map((tokens, lineIdx) => (
          <div key={lineIdx} className="flex min-h-[1.72em]">
            {showLineNumbers ? (
              <span
                aria-hidden="true"
                className="mr-5 inline-block w-6 shrink-0 select-none text-right text-[12px] text-[#f4f7f533]"
              >
                {lineIdx + 1}
              </span>
            ) : null}
            <span className="flex-1 whitespace-pre">
              {tokens.length === 0
                ? " "
                : tokens.map((tok, tokIdx) => (
                    <Fragment key={tokIdx}>
                      <span style={{ color: TOKEN_COLORS[tok.kind] }}>
                        {tok.value}
                      </span>
                    </Fragment>
                  ))}
            </span>
          </div>
        ))}
      </code>
    </pre>
  );
}
