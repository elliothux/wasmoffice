import { useCallback, useRef, useState } from "react";
import { Popover } from "@base-ui/react/popover";
import type { CommandTarget, EditorCommandApi } from "./commands.js";
import { Icon, type IconName } from "./icons.js";

const colors = [
  "000000",
  "434343",
  "666666",
  "999999",
  "CCCCCC",
  "FFFFFF",
  "B3261E",
  "E69138",
  "F1C232",
  "38761D",
  "134F5C",
  "0B5394",
  "351C75",
  "741B47",
  "CC0000",
  "274E13",
  "1155CC",
  "674EA7",
];

export interface EditorColorPaletteProps {
  commands: Pick<EditorCommandApi, "captureTarget">;
  label: string;
  custom: string;
  mixed: string;
  icon?: IconName;
  noFillLabel?: string;
  /** Six RGB hex digits, empty for no fill, or null for mixed colors. */
  value: string | null;
  disabled: boolean;
  portal: HTMLElement;
  apply(color: string, target: CommandTarget): void;
}

export function EditorColorPalette({
  commands,
  label,
  custom,
  mixed,
  value,
  icon,
  noFillLabel,
  disabled,
  portal,
  apply,
}: EditorColorPaletteProps) {
  const [open, setOpen] = useState(false);
  const target = useRef<CommandTarget | undefined>(undefined);
  const customValue = "#" + (value || "000000");
  const choose = useCallback(
    (color: string) => {
      const captured = target.current;
      target.current = undefined;
      setOpen(false);
      if (captured && !disabled) apply(color, captured);
    },
    [apply, disabled],
  );
  const bindCustomInput = useCallback(
    (input: HTMLInputElement | null) => {
      if (!input) return;
      // Native input events are previews. Only a confirmed change edits the document.
      const commit = () => choose(input.value.slice(1));
      input.addEventListener("change", commit);
      return () => input.removeEventListener("change", commit);
    },
    [choose],
  );
  return (
    <Popover.Root
      open={open}
      onOpenChange={(next) => {
        target.current = next ? commands.captureTarget() : undefined;
        setOpen(next && target.current !== undefined);
      }}
    >
      <Popover.Trigger
        className="wasmoffice-icon-command"
        data-color-tool={icon}
        disabled={disabled}
        aria-label={label}
        aria-description={
          value === null ? mixed : value ? "#" + value : noFillLabel
        }
        title={label}
      >
        {icon && <Icon name={icon} />}
        <span
          className="wasmoffice-color-chip"
          data-empty={value === "" || undefined}
          data-mixed={value === null || undefined}
          style={value ? { backgroundColor: "#" + value } : undefined}
        />
      </Popover.Trigger>
      <Popover.Portal container={portal}>
        <Popover.Positioner
          className="wasmoffice-menu-positioner"
          align="start"
          sideOffset={4}
        >
          <Popover.Popup className="wasmoffice-menu">
            <Popover.Title className="wasmoffice-menu-label">
              {label}
            </Popover.Title>
            <div className="wasmoffice-color-palette">
              {colors.map((color) => (
                <button
                  type="button"
                  key={color}
                  aria-label={"#" + color}
                  title={"#" + color}
                  aria-pressed={value?.toUpperCase() === color}
                  style={{ backgroundColor: "#" + color }}
                  onClick={() => choose(color)}
                />
              ))}
            </div>
            {noFillLabel && (
              <button
                type="button"
                className="wasmoffice-command"
                aria-pressed={value === ""}
                onClick={() => choose("")}
              >
                <Icon name="eraser" />
                {noFillLabel}
              </button>
            )}
            <label className="wasmoffice-color-custom">
              {custom}
              <input
                ref={bindCustomInput}
                type="color"
                defaultValue={customValue}
              />
            </label>
          </Popover.Popup>
        </Popover.Positioner>
      </Popover.Portal>
    </Popover.Root>
  );
}
