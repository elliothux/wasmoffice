export interface DocxContentControls {
  revision: number;
  items: DocxContentControl[];
}

export interface DocxContentControl {
  id: number;
  kind: "text" | "richText" | "dropDownList" | "comboBox" | "date" | "checkbox";
  title: string;
  tag: string;
  lock: string;
  canFill: boolean;
  canRemove: boolean;
  placeholder: boolean;
  choices: { value: string; label: string }[];
  checked: boolean;
  date: string;
  text: string;
  multiline: boolean;
  selectedValue: string;
  ranges: { paragraph: number; start: number; end: number }[];
}
