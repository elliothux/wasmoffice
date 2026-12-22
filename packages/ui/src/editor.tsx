import "./singleton.js";
import { useLayoutEffect, useRef, useState, type Ref } from "react";
import { createPortal, flushSync } from "react-dom";
import { createRoot } from "react-dom/client";
import css from "../dist/styles.js";
import { EditorController } from "./controller.js";
import { EditorShell } from "./shell.js";
import { mountEditorStyle } from "./editor-style.js";
import type {
  EditorHost,
  EditorEvents,
  EditorOptions,
  MountedProduct,
  Product,
} from "./types.js";

type ProductFactory<
  O extends EditorOptions<E, F>,
  E extends EditorHost,
  F extends Product<E>["format"],
> = (options: O) => Product<E> & { readonly format: F };

type EditorProps<
  O extends EditorOptions<E, F>,
  E extends EditorHost,
  F extends Product<E>["format"],
> = EditorEvents<MountedProduct<E, F>> & {
  editorRef?: Ref<MountedProduct<E, F>> | undefined;
  options: O;
  product: ProductFactory<O, E, F>;
  onRelease?: () => void;
};

interface Binding<E extends EditorHost, F extends Product<E>["format"]> {
  controller: EditorController<E>;
  handle: MountedProduct<E, F>;
  shadow: ShadowRoot;
  target: HTMLElement;
  portal: HTMLElement;
  active: boolean;
  started: boolean;
}

function assignRef<T>(
  ref: Ref<T> | undefined,
  value: T | null,
): (() => void) | undefined {
  if (!ref) return undefined;
  if (typeof ref === "function") {
    const cleanup = ref(value);
    return typeof cleanup === "function" ? cleanup : undefined;
  }
  ref.current = value;
  return undefined;
}

/** The host's React tree owns the shell; a portal retains Shadow DOM isolation. */
export function ProductEditor<
  O extends EditorOptions<E, F>,
  E extends EditorHost,
  F extends Product<E>["format"],
>(props: EditorProps<O, E, F>) {
  const host = useRef<HTMLDivElement>(null);
  const initial = useRef(props);
  const current = useRef(props);
  const [binding, setBinding] = useState<Binding<E, F>>();
  const [ready, setReady] = useState(false);
  const [failure, setFailure] = useState<string>();
  useLayoutEffect(() => {
    current.current = props;
  }, [props]);

  // UI effects can replay while the same DOM node still owns an open document.
  const [hostRef] = useState(() => attachHost);
  function attachHost(element: HTMLDivElement | null) {
    if (!element) return;
    host.current = element;
    const { options, product } = initial.current;
    const dom = element.ownerDocument;
    const shadow = element.shadowRoot ?? element.attachShadow({ mode: "open" });
    const releaseStyle = mountEditorStyle(shadow, css, options.styleNonce);
    const target = dom.createElement("div");
    target.style.height = "100%";
    const portal = dom.createElement("div");
    portal.dataset.wasmofficePortal = "";
    const surfaces = dom.createElement("div");
    surfaces.className = "wasmoffice-surfaces";
    shadow.append(target, portal);
    const definition = product(options);
    const controller = new EditorController(
      options,
      definition,
      element,
      surfaces,
      () => {
        releaseStyle();
        target.remove();
        portal.remove();
        if (session.active) {
          session.active = false;
          setBinding((old) => (old === session ? undefined : old));
          current.current.onRelease?.();
        }
      },
      (error) => current.current.onError?.(error),
    );
    const session: Binding<E, F> = {
      controller,
      shadow,
      target,
      portal,
      active: true,
      started: false,
      handle: {
        format: definition.format,
        getSnapshot: controller.getSnapshot,
        subscribe: controller.subscribe,
        open: controller.open,
        save: controller.save,
        print: controller.print,
        saveAs: (name) => controller.saveAs(name),
        close: controller.close,
        dispose: controller.dispose,
        create: (document) => controller.create(document),
        setTheme: (theme) => controller.setTheme(theme),
        setLocale: (locale) => controller.setLocale(locale),
        setMode: (mode) => controller.setMode(mode),
        reveal: (location, options) => controller.reveal(location, options),
        commands: controller.commands,
        get editor() {
          const file = controller.getUiSnapshot().file;
          if (!file) throw new Error("Editor is unavailable");
          return file.editor;
        },
      },
    };
    controller.mountedHandle = session.handle;
    setReady(false);
    setBinding(session);
    return () => {
      host.current = null;
      session.active = false;
      // Detach this mount immediately; an in-flight candidate can only release its own nodes.
      releaseStyle();
      target.remove();
      portal.remove();
      void controller
        .dispose()
        .catch((error: unknown) => current.current.onError?.(error));
    };
  }

  useLayoutEffect(() => {
    if (!binding?.active) return;
    binding.controller.updatePresentation(props.options);
  }, [binding, props.options]);

  // Reversible effect for React 19 Strict Mode: attach/detach ShadowRoot shortcut listener.
  useLayoutEffect(() => {
    if (!binding?.active) return;
    return binding.controller.commands.attachRoot(binding.shadow);
  }, [binding]);

  // Reversible effect for React 19 Strict Mode: bind ref only once initialized and active.
  useLayoutEffect(() => {
    if (!binding?.active || !ready) return;
    const ref = props.editorRef ?? props.ref;
    const cleanupRef = assignRef(ref, binding.handle);
    return () => {
      if (cleanupRef) {
        cleanupRef();
      } else {
        assignRef(ref, null);
      }
    };
  }, [binding, ready, props.editorRef, props.ref]);

  // Reversible effect for React 19 Strict Mode: subscribe to document changes.
  useLayoutEffect(() => {
    if (!binding?.active) return;
    const { controller, handle } = binding;
    let previous: ReturnType<typeof handle.getSnapshot> | undefined;
    const unsubscribe = controller.subscribe(() => {
      const snapshot = controller.getUiSnapshot().document;
      if (binding.active && snapshot && snapshot !== previous) {
        previous = snapshot;
        current.current.onChange?.(snapshot);
      }
    });
    return () => {
      unsubscribe();
    };
  }, [binding]);

  // Reversible effect for React 19 Strict Mode: register/unregister declarative commands.
  useLayoutEffect(() => {
    if (!binding?.active || !props.options.commands?.length) return;
    const disposers: (() => void)[] = [];
    try {
      for (const definition of props.options.commands) {
        disposers.push(binding.controller.commands.register(definition));
      }
    } catch (error) {
      for (const dispose of disposers.reverse()) dispose();
      current.current.onError?.(error);
      return;
    }
    return () => {
      for (const dispose of disposers.reverse()) dispose();
    };
  }, [binding, props.options.commands]);

  useLayoutEffect(() => {
    if (!binding?.active || binding.started) return;
    binding.started = true;
    const { controller, handle } = binding;
    // NativeSlot is attached before candidate layout begins.
    void controller
      .initialize()
      .then(
        () => {
          if (binding.active) {
            flushSync(() => setReady(true));
            current.current.onReady?.(handle);
          }
        },
        async (error: unknown) => {
          if (!binding.active) return;
          setReady(false);
          setFailure(controller.errorMessage(error));
          try {
            await controller.dispose();
          } catch (cleanup) {
            error = new AggregateError(
              [error, cleanup],
              "Mount and cleanup failed",
            );
          }
          current.current.onError?.(error);
        },
      )
      .catch((error: unknown) => current.current.onError?.(error));
  }, [binding]);

  const shadow = host.current?.shadowRoot;
  return (
    <div
      className="wasmoffice-editor"
      ref={hostRef}
      style={{ height: "100%", minHeight: 0 }}
    >
      {binding &&
        createPortal(
          <EditorShell
            controller={binding.controller}
            portal={binding.portal}
          />,
          binding.target,
        )}
      {failure && shadow && createPortal(<p role="alert">{failure}</p>, shadow)}
    </div>
  );
}

export async function mountProduct<
  O extends EditorOptions<E, F>,
  E extends EditorHost,
  F extends Product<E>["format"],
>(
  container: HTMLElement,
  options: O,
  product: ProductFactory<O, E, F>,
): Promise<MountedProduct<E, F>> {
  options.signal?.throwIfAborted();
  const target = container.ownerDocument.createElement("div");
  target.style.height = "100%";
  container.append(target);
  const root = createRoot(target);
  const ready = Promise.withResolvers<MountedProduct<E, F>>();
  let mounted = true;
  const release = () => {
    if (!mounted) return;
    mounted = false;
    try {
      root.unmount();
    } finally {
      target.remove();
    }
  };
  try {
    flushSync(() =>
      root.render(
        <ProductEditor
          options={options}
          product={product}
          onReady={ready.resolve}
          onError={ready.reject}
          onRelease={release}
        />,
      ),
    );
    return await ready.promise;
  } catch (error) {
    release();
    throw error;
  }
}
