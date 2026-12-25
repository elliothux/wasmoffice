import { SkillRegistry } from "@wasmoffice/agent-core";
import officeSkillRaw from "../../../../skills/office/SKILL.md?raw";
import officeDocxSkillRaw from "../../../../skills/office-docx/SKILL.md?raw";
import officeXlsxSkillRaw from "../../../../skills/office-xlsx/SKILL.md?raw";
import officePptxSkillRaw from "../../../../skills/office-pptx/SKILL.md?raw";
import wasmofficeSlidesSkillRaw from "../../../../skills/wasmoffice-slides/SKILL.md?raw";

const BUNDLED_SKILLS: readonly {
  readonly id: string;
  readonly source: string;
  readonly markdown: string;
}[] = [
  {
    id: "office",
    source: "skills/office/SKILL.md",
    markdown: officeSkillRaw,
  },
  {
    id: "office-docx",
    source: "skills/office-docx/SKILL.md",
    markdown: officeDocxSkillRaw,
  },
  {
    id: "office-xlsx",
    source: "skills/office-xlsx/SKILL.md",
    markdown: officeXlsxSkillRaw,
  },
  {
    id: "office-pptx",
    source: "skills/office-pptx/SKILL.md",
    markdown: officePptxSkillRaw,
  },
  {
    id: "wasmoffice-slides",
    source: "skills/wasmoffice-slides/SKILL.md",
    markdown: wasmofficeSlidesSkillRaw,
  },
];

/** Build a fresh `SkillRegistry` containing the 5 host-approved WasmOffice skills. */
export function createBundledSkillRegistry(): SkillRegistry {
  const registry = new SkillRegistry();
  for (const skill of BUNDLED_SKILLS) {
    registry.registerMarkdown(skill.id, skill.markdown, {
      source: skill.source,
      approved: true,
    });
  }
  return registry;
}
