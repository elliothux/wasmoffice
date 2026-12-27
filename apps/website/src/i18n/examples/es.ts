import type { ExampleLocaleBundle } from "./types";

export const esExampleBundle: ExampleLocaleBundle = {
  categories: {
    all: { label: "Todos", description: "Cuatro formatos, personalización UI y lotes headless" },
    docx: { label: "Docs DOCX", description: "Informes, plantillas de contrato y documentos vacíos" },
    xlsx: { label: "Hojas XLSX", description: "Modelos financieros, fórmulas y ventas" },
    pptx: { label: "Presentaciones PPTX", description: "Presentaciones de producto y revisiones" },
    pdf: { label: "PDF", description: "Búsqueda, páginas y censura real" },
    sdk: { label: "SDK y UI", description: "slots personalizados y variables CSS" },
    headless: { label: "Headless", description: "Apertura local y lotes en Node.js" },
  },
  cases: {
    "docx/business-report": {
      title: "Informe de arquitectura y rendimiento",
      summary: "Documento DOCX con múltiples párrafos, edición en línea, IME, deshacer/rehacer y exportación PDF fiel.",
      tags: ["DOCX", "Diseño CJK", "Exportar PDF"],
      metrics: "Render WasmGC local · Sin subidas",
      whatToTry: [
        "Escribe directamente en el cuerpo y observa cómo se actualizan cursor y paginación.",
        "Usa la barra superior para negrita, tamaño o deshacer/rehacer sin recargar.",
        "Exporta a PDF y revisa DevTools Network para verificar que no sale ningún archivo.",
      ],
    },
    "docx/contract-review": {
      title: "Plantilla y revisión de contrato",
      summary: "Rellenado con fillTemplate del SDK Node.js y listo para comentar y revisar en el navegador.",
      tags: ["Plantillas", "Comentarios", "Ida y vuelta"],
      metrics: "Generado en Node → Editado en Web",
      whatToTry: [
        "Revisa campos rellenados como cliente, ID y fecha, y edita cláusulas del cuerpo.",
        "Activa Solo lectura para comprobar que las ediciones se bloquean.",
        "Descarga el DOCX actualizado y ábrelo en LibreOffice o Word.",
      ],
    },
    "docx/blank-editor": {
      title: "Nuevo documento DOCX vacío",
      summary: "Usa blank: true para crear un documento OOXML vacío en el navegador sin descargar plantillas.",
      tags: ["Documento vacío", "OOXML", "Offline"],
      metrics: "Cero descargas de muestra",
      whatToTry: [
        "Escribe varios párrafos y aplica estilos de encabezado.",
        "Guarda y descarga los bytes .docx nativos en tu equipo.",
        "Cambia entre tema claro y oscuro y nota que el papel conserva su color real.",
      ],
    },
    "xlsx/financial-model": {
      title: "Modelo financiero trimestral SaaS",
      summary: "Hoja real con ingresos por suscripción, costes, beneficio neto, SUM / AVERAGE y margen.",
      tags: ["Recálculo", "Finanzas", "Repintado parcial"],
      metrics: "Fórmulas encadenadas · En vivo",
      whatToTry: [
        "Selecciona B4 y cambia 180 a 300; observa cómo se actualizan B6, B8, F4, F6, F8 y F10.",
        "Haz clic en F10 e inspecciona =F8/F6 en la barra de fórmulas.",
        "Guarda una copia XLSX y confirma que se preservan valores y fórmulas.",
      ],
    },
    "xlsx/sales-analysis": {
      title: "Análisis regional de ventas",
      summary: "Muestra objetivos, ventas reales y porcentaje de logro para integrar en paneles BI u operativos.",
      tags: ["Informes", "Fórmulas", "XLSX → PDF"],
      metrics: "Cálculo separado de la vista",
      whatToTry: [
        "Edita los valores reales (C4:C7) y observa cómo cambian los porcentajes (D4:D7) y totales.",
        "Introduce una nueva fórmula como =MAX(C4:C7) en una celda vacía.",
        "Prueba el modo Solo lectura para previsualizar informes protegidos.",
      ],
    },
    "xlsx/blank-workbook": {
      title: "Nuevo libro vacío",
      summary: "Inicializa un libro XLSX vacío dentro del Worker del navegador usando blank: true.",
      tags: ["Libro vacío", "Motor de fórmulas", "OffscreenCanvas"],
      metrics: "Creado en el núcleo del navegador",
      whatToTry: [
        "Escribe números en A1 y A2, luego =SUM(A1:A2) en A3 y pulsa Enter.",
        "Añade o renombra hojas y prueba el historial de deshacer/rehacer.",
        "Abre un .csv o .tsv local para comparar la importación.",
      ],
    },
    "pptx/product-pitch": {
      title: "Editor de presentaciones de producto",
      summary: "Carga el motor pptx.wasm independiente bajo demanda con diseños maestros, formas, presentación y PDF.",
      tags: ["Maestros", "Formas", "Presentación"],
      metrics: "pptx.wasm cargado bajo demanda",
      whatToTry: [
        "Inserta diapositivas, formas o cuadros de texto y muévelos o redimensiónalos.",
        "Usa Abrir archivo para cargar tu propio .pptx de forma local.",
        "Exporta a PDF estático y verifica la composición y capas.",
      ],
    },
    "pptx/quarterly-review": {
      title: "Revisión trimestral de ingeniería",
      summary: "Muestra gestión de diapositivas, deshacer/rehacer, guardado local y bloqueo de objetos.",
      tags: ["Diapositivas", "PPTX → PDF", "Guardado local"],
      metrics: "Caché de miniaturas en Worker",
      whatToTry: [
        "Cambia estilos de tema e inserta texto o figuras geométricas.",
        "Observa cómo las miniaturas laterales se actualizan en segundo plano.",
        "Abre Playground en pantalla completa para editar sin distracciones.",
      ],
    },
    "pdf/architecture-brief": {
      title: "Visor y búsqueda de resumen PDF",
      summary: "Exportado desde DOCX por el mismo núcleo, con coordenadas originales, búsqueda, páginas y anotaciones.",
      tags: ["Grafo origen", "Búsqueda", "Rotar páginas"],
      metrics: "Salida DOCX → PDF del mismo núcleo",
      whatToTry: [
        "Busca términos como MoonBit o WasmGC en todo el documento.",
        "Rota una página o añade una anotación con cambios transaccionales locales.",
        "Descarga el PDF modificado sin ningún servidor externo.",
      ],
    },
    "pdf/release-checklist": {
      title: "Lista de seguridad y censura real",
      summary: "Muestra anotaciones, organización de páginas y censura real que elimina físicamente el contenido subyacente.",
      tags: ["Censura real", "Anotaciones", "Organizar"],
      metrics: "Ruta dedicada de saneamiento",
      whatToTry: [
        "Localiza demo@example.invalid para probar selección y marcado.",
        "Abre el organizador de páginas para rotar y reordenar.",
        "Carga cualquier PDF local multipágina para probar búsqueda y velocidad.",
      ],
    },
    "sdk/custom-toolbar-slots": {
      title: "Barra personalizada con slots",
      summary: "Sin iframes: sustituye la barra predeterminada con slots.toolbar y ejecuta comandos con EditorCommand API.",
      tags: ["slots", "Sin iframe", "Comandos"],
      metrics: "Shell React 19 componible",
      whatToTry: [
        "Pulsa los botones esmeralda personalizados (Negrita, Cursiva, Deshacer, Guardar).",
        "Cambia a la pestaña Código para ver la implementación completa de slots.toolbar.",
        "Comprueba que el editor y la barra comparten el mismo ShadowRoot y sesión.",
      ],
    },
    "sdk/custom-theme-vars": {
      title: "Temas dinámicos con variables CSS",
      summary: "Personaliza colores y densidad con --wasmoffice-editor-* sin editar el código fuente ni instalar Tailwind.",
      tags: ["Shadow DOM", "Variables CSS", "Aislado"],
      metrics: "El tema respeta los colores del documento",
      whatToTry: [
        "Alterna los ajustes superiores (Esmeralda / Ámbar / Verde azulado / Amplio).",
        "Comprueba que el color de la hoja no cambia mientras sí cambia el marco.",
        "Abre Código para inspeccionar todas las variables CSS disponibles.",
      ],
    },
    "headless/local-exchange": {
      title: "Apertura y conversión local",
      summary: "Arrastra cualquier .docx, .xlsx, .pptx o .pdf para editar y guardar dentro de WasmGC sin subir nada.",
      badge: "Local",
      tags: ["Arrastrar", "Detección automática", "Privacidad"],
      metrics: "Los archivos nunca salen del navegador",
      whatToTry: [
        "Abre DevTools Network y confirma que no hay ninguna subida.",
        "Arrastra un DOCX, XLSX, CSV, PPTX o PDF local para elegir su motor automáticamente.",
        "Edita y pulsa Guardar para descargar el archivo actualizado.",
      ],
    },
    "headless/node-batch": {
      title: "Lotes headless en Node.js >=24 y PDF",
      summary: "Sin navegador headless ni LibreOffice: rellena plantillas, recalcula fórmulas y exporta PDF en Node.js.",
      tags: ["Node 24+ ESM", "Sin UI", "Por lotes"],
      metrics: "Mismo motor WasmGC que el navegador",
      whatToTry: [
        "Abre Código para copiar el script Node.js >=24 ESM para los cuatro formatos.",
        "Previsualiza el modelo financiero generado por ese script.",
        "Consulta la guía del SDK Node.js para grupos de Workers y guardado en streaming.",
      ],
    },
  },
};
