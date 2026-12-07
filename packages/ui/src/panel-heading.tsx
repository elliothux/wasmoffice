import {
  Children,
  createContext,
  isValidElement,
  useContext,
  type ComponentPropsWithoutRef,
  type ReactNode,
} from "react";

export const PanelTitleContext = createContext<string | undefined>(undefined);

function headingText(children: ReactNode): string {
  return Children.toArray(children)
    .map((child) => {
      if (typeof child === "string" || typeof child === "number")
        return String(child);
      if (isValidElement<{ children?: ReactNode }>(child))
        return headingText(child.props.children);
      return "";
    })
    .join("");
}

export function useRepeatedPanelHeading(children: ReactNode): boolean {
  const title = useContext(PanelTitleContext);
  return title !== undefined && title.trim() === headingText(children).trim();
}

export function EditorPanelHeading({
  as: Tag = "h3",
  children,
  className,
  ...props
}: ComponentPropsWithoutRef<"h3"> & {
  as?: "h2" | "h3" | "h4" | "legend";
}) {
  const repeated = useRepeatedPanelHeading(children);
  return (
    <Tag
      {...props}
      className={
        repeated
          ? [className, "wasmoffice-repeat-heading"].filter(Boolean).join(" ")
          : className
      }
    >
      {children}
    </Tag>
  );
}
