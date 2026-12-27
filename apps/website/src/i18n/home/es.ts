import type { HomeMessages } from "../types";
import { integrationSnippets } from "./snippets";

export const esHomeMessages: HomeMessages = {
  metadata: {
    title: "wasmoffice — El motor Office del futuro",
    description:
      "SDK Office de código abierto, sin dependencias, embebible, extensible y de alto rendimiento para cualquier ecosistema.",
  },
  nav: {
    ariaLabel: "Navegación principal",
    examples: "Ejemplos",
    docs: "Docs",
    github: "GitHub",
    languageLabel: "Cambiar idioma",
    currentLocale: "Español",
    locales: [
      { code: "en", label: "English" },
      { code: "zh", label: "简体中文" },
      { code: "ja", label: "日本語" },
      { code: "ko", label: "한국어" },
      { code: "es", label: "Español", active: true },
    ],
    menuOpen: "Abrir menú",
    menuClose: "Cerrar menú",
  },
  hero: {
    title: "El motor Office del futuro",
    subtitle:
      "SDK Office de código abierto, sin dependencias, embebible, extensible y de alto rendimiento",
    primaryCta: "Inicio rápido",
    installCmd: "npm i @wasmoffice/react",
    installTablistLabel: "Seleccionar lenguaje de instalación",
    copiedLabel: "Copiado",
  },
  demo: {
    openLocalFile: "Abrir archivo",
    editMode: "Editar",
    viewMode: "Solo lectura",
    fullscreen: "Pantalla completa",
    tabs: [
      {
        id: "xlsx",
        label: "Hojas XLSX",
        sampleUrl: "/samples/financial-model.xlsx",
        sampleName: "financial-model.xlsx",
        playgroundHref: "/es/playground/xlsx/financial-model/",
        accent: "#34d399",
      },
      {
        id: "docx",
        label: "Docs DOCX",
        sampleUrl: "/samples/business-report.docx",
        sampleName: "business-report.docx",
        playgroundHref: "/es/playground/docx/business-report/",
        accent: "#60a5fa",
      },
      {
        id: "pptx",
        label: "Presentaciones PPTX",
        sampleUrl: "/samples/product-pitch.pptx",
        sampleName: "product-pitch.pptx",
        playgroundHref: "/es/playground/pptx/product-pitch/",
        accent: "#fb923c",
      },
      {
        id: "pdf",
        label: "PDF",
        sampleUrl: "/samples/architecture-brief.pdf",
        sampleName: "architecture-brief.pdf",
        playgroundHref: "/es/playground/pdf/architecture-brief/",
        accent: "#f87171",
      },
    ],
  },
  integration: {
    heading: "Crea Office de forma nativa\nen tu lenguaje",
    subheading:
      "Incrusta un editor personalizable en tu interfaz o procesa documentos por lotes en servidor y apps nativas con una sola instalación.",
    highlights: [
      {
        title: "Integra la UI en pocas líneas",
        description:
          "Olvida los iframes rígidos. Monta componentes React, Vue, Svelte, Solid o Web Components con slots de barra de herramientas, temas y flujos propios.",
      },
      {
        title: "Consistencia total sin dependencias",
        description:
          "Navegadores, servidores y apps nativas comparten un mismo núcleo de alto rendimiento, sin navegadores headless ni servicios externos.",
      },
      {
        title: "API tipada preparada para crecer",
        description:
          "Desde plantillas y recálculo de fórmulas hasta conversión de formatos, una API de comandos tipada impulsa plugins y flujos de IA.",
      },
    ],
    tablistLabel: "Seleccionar ejemplo de lenguaje y entorno",
    copyInstallTitle: "Haz clic para copiar el comando de instalación",
    copyLabel: "Copiar",
    copiedLabel: "Copiado",
    snippets: integrationSnippets,
  },
  formats: {
    heading: "Cuatro formatos, un núcleo nativo",
    isoLabelSuffix: "diagrama isométrico 2.5D",
    items: [
      {
        id: "docx",
        ext: "DOCX",
        name: "Documentos",
        accentColor: "#60a5fa",
        tagline: "Maquetación en línea, comentarios, plantillas y exportación a PDF",
        examplePath: "/es/examples/docx/business-report/",
        docsPath: "/en/docs/formats/docx/",
      },
      {
        id: "xlsx",
        ext: "XLSX",
        name: "Hojas de cálculo",
        accentColor: "#34d399",
        tagline: "Recálculo en vivo, matrices dinámicas, tablas dinámicas y gráficos",
        examplePath: "/es/examples/xlsx/financial-model/",
        docsPath: "/en/docs/formats/xlsx/",
      },
      {
        id: "pptx",
        ext: "PPTX",
        name: "Presentaciones",
        accentColor: "#fb923c",
        tagline: "Herencia de diseños maestros, gráficos vectoriales y presentación",
        examplePath: "/es/examples/pptx/product-pitch/",
        docsPath: "/en/docs/formats/pptx/",
      },
      {
        id: "pdf",
        ext: "PDF",
        name: "Documentos",
        accentColor: "#f87171",
        tagline: "Búsqueda completa, edición de páginas, censura real y conversión Office",
        examplePath: "/es/examples/pdf/architecture-brief/",
        docsPath: "/en/docs/formats/pdf/",
      },
    ],
  },
  features: {
    heading: "Matriz completa de capacidades para desarrolladores",
    subheading:
      "Desde el motor de maquetación y SDK Headless hasta plugins, colaboración en tiempo real y herramientas para agentes.",
    items: [
      {
        id: "layout",
        title: "Motor unificado de maquetación y render",
        description:
          "Diseño multiplataforma y conformado de glifos con salida idéntica en Canvas del navegador y rasterizado fuera de línea.",
        accentColor: "#69ecbf",
      },
      {
        id: "headless",
        title: "SDK Headless",
        description:
          "Sin DOM ni navegador. Analiza, edita, recalcula y exporta por lotes en servidores, Workers y procesos nativos.",
        accentColor: "#38bdf8",
      },
      {
        id: "components",
        title: "Slots de componentes y multiplataforma",
        description:
          "UI aislada con Shadow DOM, componentes React y Web Components con barras de herramientas y temas personalizables.",
        accentColor: "#60a5fa",
      },
      {
        id: "formula",
        title: "Motor de fórmulas y análisis",
        description:
          "Admite matrices dinámicas, recálculo entre hojas, tablas dinámicas, formato condicional, Goal Seek y funciones personalizadas.",
        accentColor: "#34d399",
      },
      {
        id: "streaming",
        title: "Archivos grandes y recuperación",
        description:
          "Lectura por rangos HTTP, edición parcial de hojas dispersas de millones de filas, caché de páginas y recuperación ante fallos.",
        accentColor: "#2dd4bf",
      },
      {
        id: "plugins",
        title: "Transacciones atómicas y plugins",
        description:
          "Operaciones en lotes atómicos con deshacer, registro de plugins, objetos incrustados y lectura fiel sin plugins.",
        accentColor: "#fb923c",
      },
      {
        id: "ai",
        title: "Revisión IA y herramientas MCP",
        description:
          "Catálogo nativo CLI y MCP para auditar documentos, simular cambios y aplicar escrituras atómicas tras aprobación humana.",
        accentColor: "#c084fc",
      },
      {
        id: "collab",
        title: "Colaboración en vivo y fusión offline",
        description:
          "Sincronización de registros transaccionales, reconexión y fusión concurrente manteniendo el historial personal de deshacer.",
        accentColor: "#f59e0b",
      },
      {
        id: "formats",
        title: "Conversión e importadores extensibles",
        description:
          "Conversión bidireccional DOCX / XLSX / PPTX / PDF y exportación de imprenta, extensible con Markdown, HTML e importadores.",
        accentColor: "#a78bfa",
      },
      {
        id: "diff",
        title: "Comparación y control de cambios",
        description:
          "Comparación estructural precisa con seguimiento de revisiones, hilos de comentarios y controles de contenido.",
        accentColor: "#818cf8",
      },
      {
        id: "security",
        title: "Censura real y firma digital",
        description:
          "Elimina físicamente texto e imágenes sensibles en lugar de ocultarlos, además de validar y aplicar firmas incrementales en PDF.",
        accentColor: "#f87171",
      },
      {
        id: "providers",
        title: "Proveedores host y ecosistema",
        description:
          "Interfaces estándar para conectar OCR con búsqueda, corrección gramatical, gestión de citas y hospedaje de fuentes.",
        accentColor: "#f472b6",
      },
    ],
  },
  cta: {
    heading: "El motor Office del futuro",
    subheading:
      "SDK Office de código abierto, sin dependencias, embebible, extensible y de alto rendimiento",
    primaryLabel: "Inicio rápido",
    secondaryLabel: "Ejemplos",
  },
  footer: {
    tagline:
      "SDK Office de código abierto, sin dependencias, embebible, extensible y de alto rendimiento",
    columns: [
      {
        title: "Producto",
        links: [
          { label: "Ejemplos en vivo", href: "/es/examples/" },
          { label: "Docs DOCX", href: "/es/examples/docx/business-report/" },
          { label: "Hojas XLSX", href: "/es/examples/xlsx/financial-model/" },
          { label: "Presentaciones PPTX", href: "/es/examples/pptx/product-pitch/" },
          { label: "PDF", href: "/es/examples/pdf/architecture-brief/" },
        ],
      },
      {
        title: "Desarrolladores",
        links: [
          { label: "Inicio rápido", href: "/en/docs/get-started/" },
          { label: "React SDK", href: "/en/docs/sdks/react/" },
          { label: "Node.js SDK", href: "/en/docs/sdks/node/" },
          { label: "CLI nativa", href: "/en/docs/sdks/cli/" },
          { label: "Bindings multilenguaje", href: "/en/docs/sdks/bindings/" },
          { label: "Compatibilidad", href: "/en/docs/reference/compatibility/" },
        ],
      },
      {
        title: "Código abierto",
        links: [
          { label: "GitHub", href: "https://github.com/elliothux/wasmoffice" },
          { label: "Paquetes y rutas", href: "/en/docs/reference/packages/" },
          { label: "Arquitectura", href: "/en/docs/reference/architecture/" },
        ],
      },
    ],
    copyright: "© 2026 wasmoffice · Apache-2.0",
  },
};
