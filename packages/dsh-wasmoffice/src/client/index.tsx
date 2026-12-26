import { WASMOFFICE_TAB_ID, WASMOFFICE_TAB_KIND } from "../live-protocol.js";
import {
  fileAddressBasename,
  parseFileAddress,
  type DshClientContext,
  type SidebarRightTabsService,
} from "./dsh-client-types.js";
import { WasmofficeHeaderTrigger } from "./header-trigger.js";
import {
  WASMOFFICE_LOCALE_NAMESPACE,
  createTranslator,
  enStrings,
  zhStrings,
} from "./locales.js";
import { injectWasmofficeStyles } from "./styles.js";
import { WasmofficeTabBody, WasmofficeTabTitle } from "./wasmoffice-tab.js";

export const inject = ["slots", "locale"];

function runEffect(
  ctx: DshClientContext,
  callback: () => (() => void) | void,
  label: string,
): void {
  if (typeof ctx.effect === "function") {
    ctx.effect(callback, label);
  } else {
    callback();
  }
}

function registerSidebarTab(
  ctx: DshClientContext,
  t: (key: string) => string,
  getLocale: () => string | undefined,
): () => void {
  const tabs = ctx.get?.("sidebarRightTabs") as
    SidebarRightTabsService | undefined;
  if (!tabs) return () => {};
  const disposeBody = ctx.slots.inject("sidebar.right.pane.tab", () =>
    ctx.slots.register(
      {
        name: "sidebar.right.pane.tab",
        key: WASMOFFICE_TAB_ID,
        locale: WASMOFFICE_LOCALE_NAMESPACE,
        inject: (sessionId?: string) => ({ t, sessionId, getLocale }),
      },
      WasmofficeTabBody,
    ),
  );
  const disposeTitle = ctx.slots.inject("sidebar.right.pane.tab.title", () =>
    ctx.slots.register(
      {
        name: "sidebar.right.pane.tab.title",
        key: WASMOFFICE_TAB_ID,
        locale: WASMOFFICE_LOCALE_NAMESPACE,
        inject: (sessionId?: string) => ({ t, sessionId, getLocale }),
      },
      WasmofficeTabTitle,
    ),
  );
  const disposeType = tabs.register({
    id: WASMOFFICE_TAB_ID,
    kind: WASMOFFICE_TAB_KIND,
    patterns: ["*.pptx", "*.docx", "*.xlsx", "*.pdf"],
    priority: "extension",
    keepMounted: true,
    canOpen: (address) => {
      if (!address.startsWith("dsh-resource://file/")) return true;
      return parseFileAddress(address)?.scope === "session";
    },
    title: (address) =>
      address.startsWith("dsh-resource://file/")
        ? fileAddressBasename(address)
        : t("tabTitle"),
  });
  return () => {
    disposeType();
    disposeTitle();
    disposeBody();
  };
}

/** Register WasmOffice's standardized DSH right-sidebar tab and live trigger. */
export function apply(ctx: DshClientContext): void {
  runEffect(ctx, () => injectWasmofficeStyles(), "wasmoffice: client styles");
  if (ctx.locale) {
    runEffect(
      ctx,
      () =>
        ctx.locale!.register(WASMOFFICE_LOCALE_NAMESPACE, {
          zh: zhStrings,
          en: enStrings,
        }),
      "wasmoffice: locale",
    );
  }
  const getLocale = (): string | undefined =>
    ctx.locale?.getSnapshot?.().active;
  const t = createTranslator(getLocale);

  if (typeof ctx.inject === "function") {
    ctx.inject(["sidebarRightTabs"], (scope) => {
      runEffect(
        scope,
        () => registerSidebarTab(scope, t, getLocale),
        "wasmoffice: sidebar right tab",
      );
    });
  } else if (ctx.get?.("sidebarRightTabs")) {
    runEffect(
      ctx,
      () => registerSidebarTab(ctx, t, getLocale),
      "wasmoffice: sidebar right tab",
    );
  }

  runEffect(
    ctx,
    () =>
      ctx.slots.inject("conversation.session.header.utilities", () =>
        ctx.slots.register(
          {
            name: "conversation.session.header.utilities",
            id: "wasmoffice-live-trigger",
            order: -5,
            locale: WASMOFFICE_LOCALE_NAMESPACE,
            inject: (sessionId?: string) => ({ sid: sessionId, ctx }),
          },
          WasmofficeHeaderTrigger,
        ),
      ),
    "wasmoffice: header trigger",
  );
}
