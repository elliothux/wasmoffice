import type { Locale } from "./config";

export interface UiMessages {
  homeDemo: {
    tablistAria: string;
    themeToggleAria: string;
    unsupportedFormatNotice: string;
    exportedPrefix: string;
  };
  examplesCatalog: {
    pageTitle: string;
    pageDescription: string;
    heading: string;
    categorySelectAria: string;
    thumbFinHeaders: readonly [string, string, string, string];
    thumbFinRows: readonly string[];
    thumbRegions: readonly [string, string, string, string];
  };
  workspace: {
    toggleSidebarAria: string;
    casesBtn: string;
    backLabel: string;
    allLabel: string;
    tabSwitcherAria: string;
    previewTab: string;
    sourceTab: (count: number) => string;
    openFile: string;
    editMode: string;
    viewMode: string;
    toggleThemeAria: string;
    openPlaygroundAria: string;
    fullscreenAria: string;
    filterPlaceholder: string;
    unsupportedFormatNotice: string;
    loadedPrefix: string;
    exportedPrefix: string;
    themePresets: {
      emerald: string;
      amber: string;
      "teal-light": string;
      spacious: string;
    };
  };
  sourceCodeViewer: {
    copy: string;
    copied: string;
    downloadFile: string;
    downloadAll: string;
  };
  liveEditor: {
    editorAria: (formatUpper: string) => string;
    loading: (formatUpper: string) => string;
    unsupportedBrowserError: string;
    envNoticeBadge: string;
    envNoticeTitle: string;
    envNoticeBody: string;
    loadFailedBadge: string;
    loadFailedHint: string;
    sampleFetchFailed: (status: number, name: string) => string;
    customToolbarBadge: string;
    customToolbarSub: string;
    cmdUndo: string;
    cmdRedo: string;
    cmdBold: string;
    cmdItalic: string;
    cmdUnderline: string;
    cmdSavePdf: string;
    cmdSaveCopy: string;
  };
  docsChrome: {
    backHome: string;
    examplesLink: string;
    menu: string;
    navigation: string;
    homeNavLabel: string;
    examplesNavLabel: string;
  };
}

const uiByLocale: Record<Locale, UiMessages> = {
  en: {
    homeDemo: {
      tablistAria: "Switch sample document format",
      themeToggleAria: "Toggle editor light or dark theme",
      unsupportedFormatNotice: "Supported: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      exportedPrefix: "Exported: ",
    },
    examplesCatalog: {
      pageTitle: "Examples — wasmoffice",
      pageDescription:
        "14 interactive examples covering DOCX, XLSX, PPTX, PDF, custom UI slots, and Node.js headless workflows.",
      heading: "Live Examples",
      categorySelectAria: "Select example category",
      thumbFinHeaders: ["Metric", "Q1", "Q2", "Total"],
      thumbFinRows: ["Sub", "180", "245", "425", "Lic", "60", "95", "155", "Net", "95", "180", "275"],
      thumbRegions: ["East", "South", "North", "West"],
    },
    workspace: {
      toggleSidebarAria: "Toggle example directory",
      casesBtn: "Cases",
      backLabel: "Back",
      allLabel: "All",
      tabSwitcherAria: "Switch between preview and source code",
      previewTab: "Preview",
      sourceTab: (count) => `Source (${count})`,
      openFile: "Open File",
      editMode: "Edit",
      viewMode: "Read-only",
      toggleThemeAria: "Toggle theme",
      openPlaygroundAria: "Open fullscreen Playground",
      fullscreenAria: "Browser fullscreen",
      filterPlaceholder: "Filter examples…",
      unsupportedFormatNotice: "Supported: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      loadedPrefix: "Loaded: ",
      exportedPrefix: "Exported: ",
      themePresets: {
        emerald: "Emerald",
        amber: "Amber",
        "teal-light": "Teal Light",
        spacious: "Spacious",
      },
    },
    sourceCodeViewer: {
      copy: "Copy",
      copied: "Copied",
      downloadFile: "Download",
      downloadAll: "Download all",
    },
    liveEditor: {
      editorAria: (fmt) => `${fmt} live editor`,
      loading: (fmt) => `Loading ${fmt}…`,
      unsupportedBrowserError: "This browser does not support WasmGC",
      envNoticeBadge: "Browser Notice",
      envNoticeTitle: "This browser does not support WasmGC or Workers",
      envNoticeBody:
        "wasmoffice targets modern Chrome / Chromium browsers. Open this page in Chrome or Edge to try full local editing.",
      loadFailedBadge: "Load Failed",
      loadFailedHint:
        "Make sure you have run bun run build and bun run website:prepare to stage local Wasm and sample assets.",
      sampleFetchFailed: (status, name) => `Failed to load sample (HTTP ${status}): ${name}`,
      customToolbarBadge: "Custom slots.toolbar",
      customToolbarSub: "Powered by EditorCommand API",
      cmdUndo: "Undo",
      cmdRedo: "Redo",
      cmdBold: "Bold",
      cmdItalic: "Italic",
      cmdUnderline: "Underline",
      cmdSavePdf: "Save PDF",
      cmdSaveCopy: "Save Copy",
    },
    docsChrome: {
      backHome: "← Home",
      examplesLink: "Examples ↗",
      menu: "Menu",
      navigation: "Navigation",
      homeNavLabel: "Home",
      examplesNavLabel: "Live Examples",
    },
  },
  zh: {
    homeDemo: {
      tablistAria: "切换示例文档格式",
      themeToggleAria: "切换编辑器明暗主题",
      unsupportedFormatNotice: "支持 .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      exportedPrefix: "已导出：",
    },
    examplesCatalog: {
      pageTitle: "示例 — wasmoffice",
      pageDescription: "14 个可交互运行的 DOCX、XLSX、PPTX、PDF、UI 定制与 Node.js 源码示例。",
      heading: "在线示例",
      categorySelectAria: "选择案例分类",
      thumbFinHeaders: ["指标", "Q1", "Q2", "合计"],
      thumbFinRows: ["订阅", "180", "245", "425", "授权", "60", "95", "155", "利润", "95", "180", "275"],
      thumbRegions: ["华东", "华南", "华北", "西南"],
    },
    workspace: {
      toggleSidebarAria: "切换案例目录",
      casesBtn: "案例",
      backLabel: "返回",
      allLabel: "全部",
      tabSwitcherAria: "切换预览与源码",
      previewTab: "预览",
      sourceTab: (count) => `源码 (${count})`,
      openFile: "打开文件",
      editMode: "编辑",
      viewMode: "只读",
      toggleThemeAria: "切换主题",
      openPlaygroundAria: "打开全屏 Playground",
      fullscreenAria: "浏览器全屏",
      filterPlaceholder: "筛选案例…",
      unsupportedFormatNotice: "支持 .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      loadedPrefix: "已加载：",
      exportedPrefix: "已导出：",
      themePresets: {
        emerald: "翡翠",
        amber: "琥珀",
        "teal-light": "青蓝",
        spacious: "宽松",
      },
    },
    sourceCodeViewer: {
      copy: "复制",
      copied: "已复制",
      downloadFile: "下载文件",
      downloadAll: "下载全部",
    },
    liveEditor: {
      editorAria: (fmt) => `${fmt} 在线编辑器`,
      loading: (fmt) => `正在加载 ${fmt}…`,
      unsupportedBrowserError: "当前浏览器不支持 WasmGC",
      envNoticeBadge: "浏览器环境提示",
      envNoticeTitle: "当前浏览器暂不支持 WasmGC 或 Worker",
      envNoticeBody:
        "wasmoffice 当前优先支持新版 Chrome / Chromium 内核。请使用 Chrome 或 Edge 打开本页面体验完整的本地交互编辑。",
      loadFailedBadge: "加载失败",
      loadFailedHint:
        "请确认已运行 bun run build 与 bun run website:prepare 准备本地 Wasm 与样本资源。",
      sampleFetchFailed: (status, name) => `样本加载失败（HTTP ${status}）：${name}`,
      customToolbarBadge: "自定义 slots.toolbar",
      customToolbarSub: "通过 EditorCommand API 驱动",
      cmdUndo: "撤销",
      cmdRedo: "重做",
      cmdBold: "加粗",
      cmdItalic: "斜体",
      cmdUnderline: "下划线",
      cmdSavePdf: "保存 PDF",
      cmdSaveCopy: "保存本地副本",
    },
    docsChrome: {
      backHome: "← 官网首页",
      examplesLink: "在线示例 ↗",
      menu: "菜单",
      navigation: "导航",
      homeNavLabel: "官网首页",
      examplesNavLabel: "在线示例",
    },
  },
  ja: {
    homeDemo: {
      tablistAria: "サンプル文書形式を切り替え",
      themeToggleAria: "エディタの明暗テーマを切り替え",
      unsupportedFormatNotice: "対応形式: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      exportedPrefix: "書き出し完了: ",
    },
    examplesCatalog: {
      pageTitle: "サンプル — wasmoffice",
      pageDescription:
        "DOCX、XLSX、PPTX、PDF、UI カスタマイズ、Node.js ヘッドレス処理の 14 個のインタラクティブ例。",
      heading: "オンラインサンプル",
      categorySelectAria: "カテゴリを選択",
      thumbFinHeaders: ["指標", "Q1", "Q2", "合計"],
      thumbFinRows: ["購読", "180", "245", "425", "許諾", "60", "95", "155", "利益", "95", "180", "275"],
      thumbRegions: ["東部", "南部", "北部", "西部"],
    },
    workspace: {
      toggleSidebarAria: "サンプル一覧を切り替え",
      casesBtn: "一覧",
      backLabel: "戻る",
      allLabel: "すべて",
      tabSwitcherAria: "プレビューとソースコードを切り替え",
      previewTab: "プレビュー",
      sourceTab: (count) => `ソース (${count})`,
      openFile: "ファイルを開く",
      editMode: "編集",
      viewMode: "閲覧のみ",
      toggleThemeAria: "テーマ切り替え",
      openPlaygroundAria: "全画面 Playground を開く",
      fullscreenAria: "ブラウザ全画面",
      filterPlaceholder: "サンプルを絞り込む…",
      unsupportedFormatNotice: "対応形式: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      loadedPrefix: "読み込み完了: ",
      exportedPrefix: "書き出し完了: ",
      themePresets: {
        emerald: "エメラルド",
        amber: "アンバー",
        "teal-light": "ティール",
        spacious: "ゆったり",
      },
    },
    sourceCodeViewer: {
      copy: "コピー",
      copied: "コピーしました",
      downloadFile: "保存",
      downloadAll: "すべて保存",
    },
    liveEditor: {
      editorAria: (fmt) => `${fmt} オンラインエディタ`,
      loading: (fmt) => `${fmt} を読み込み中…`,
      unsupportedBrowserError: "このブラウザは WasmGC に対応していません",
      envNoticeBadge: "ブラウザ環境",
      envNoticeTitle: "このブラウザは WasmGC または Worker に未対応です",
      envNoticeBody:
        "wasmoffice は最新の Chrome / Chromium に対応しています。ローカル編集を体験するには Chrome または Edge で開いてください。",
      loadFailedBadge: "読み込み失敗",
      loadFailedHint:
        "bun run build と bun run website:prepare を実行してローカル Wasm とサンプルを準備してください。",
      sampleFetchFailed: (status, name) => `サンプルの読み込みに失敗しました (HTTP ${status}): ${name}`,
      customToolbarBadge: "カスタム slots.toolbar",
      customToolbarSub: "EditorCommand API で駆動",
      cmdUndo: "元に戻す",
      cmdRedo: "やり直し",
      cmdBold: "太字",
      cmdItalic: "斜体",
      cmdUnderline: "下線",
      cmdSavePdf: "PDF を保存",
      cmdSaveCopy: "コピーを保存",
    },
    docsChrome: {
      backHome: "← ホーム",
      examplesLink: "サンプル ↗",
      menu: "メニュー",
      navigation: "ナビゲーション",
      homeNavLabel: "ホーム",
      examplesNavLabel: "オンラインサンプル",
    },
  },
  ko: {
    homeDemo: {
      tablistAria: "예제 문서 포맷 전환",
      themeToggleAria: "편집기 밝은/어두운 테마 전환",
      unsupportedFormatNotice: "지원 형식: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      exportedPrefix: "내보냄: ",
    },
    examplesCatalog: {
      pageTitle: "예제 — wasmoffice",
      pageDescription:
        "DOCX, XLSX, PPTX, PDF, UI 커스터마이징, Node.js 헤드리스 워크플로를 담은 14개의 인터랙티브 예제.",
      heading: "라이브 예제",
      categorySelectAria: "예제 카테고리 선택",
      thumbFinHeaders: ["지표", "Q1", "Q2", "합계"],
      thumbFinRows: ["구독", "180", "245", "425", "라이선스", "60", "95", "155", "이익", "95", "180", "275"],
      thumbRegions: ["동부", "남부", "북부", "서부"],
    },
    workspace: {
      toggleSidebarAria: "예제 목록 전환",
      casesBtn: "목록",
      backLabel: "뒤로",
      allLabel: "전체",
      tabSwitcherAria: "미리보기와 소스 코드 전환",
      previewTab: "미리보기",
      sourceTab: (count) => `소스 (${count})`,
      openFile: "파일 열기",
      editMode: "편집",
      viewMode: "읽기 전용",
      toggleThemeAria: "테마 전환",
      openPlaygroundAria: "전체 화면 Playground 열기",
      fullscreenAria: "브라우저 전체 화면",
      filterPlaceholder: "예제 필터…",
      unsupportedFormatNotice: "지원 형식: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      loadedPrefix: "불러옴: ",
      exportedPrefix: "내보냄: ",
      themePresets: {
        emerald: "에메랄드",
        amber: "앰버",
        "teal-light": "틸 라이트",
        spacious: "여유롭게",
      },
    },
    sourceCodeViewer: {
      copy: "복사",
      copied: "복사됨",
      downloadFile: "다운로드",
      downloadAll: "전체 다운로드",
    },
    liveEditor: {
      editorAria: (fmt) => `${fmt} 라이브 편집기`,
      loading: (fmt) => `${fmt} 불러오는 중…`,
      unsupportedBrowserError: "이 브라우저는 WasmGC를 지원하지 않습니다",
      envNoticeBadge: "브라우저 안내",
      envNoticeTitle: "현재 브라우저가 WasmGC 또는 Worker를 지원하지 않습니다",
      envNoticeBody:
        "wasmoffice는 최신 Chrome / Chromium 브라우저를 우선 지원합니다. Chrome 또는 Edge에서 열어 로컬 편집을 체험하세요.",
      loadFailedBadge: "불러오기 실패",
      loadFailedHint:
        "bun run build 및 bun run website:prepare를 실행해 로컬 Wasm과 샘플 자산을 준비했는지 확인하세요.",
      sampleFetchFailed: (status, name) => `샘플 불러오기 실패 (HTTP ${status}): ${name}`,
      customToolbarBadge: "커스텀 slots.toolbar",
      customToolbarSub: "EditorCommand API로 제어",
      cmdUndo: "실행 취소",
      cmdRedo: "다시 실행",
      cmdBold: "굵게",
      cmdItalic: "기울임",
      cmdUnderline: "밑줄",
      cmdSavePdf: "PDF 저장",
      cmdSaveCopy: "사본 저장",
    },
    docsChrome: {
      backHome: "← 홈",
      examplesLink: "예제 ↗",
      menu: "메뉴",
      navigation: "내비게이션",
      homeNavLabel: "홈",
      examplesNavLabel: "라이브 예제",
    },
  },
  es: {
    homeDemo: {
      tablistAria: "Cambiar formato de documento de ejemplo",
      themeToggleAria: "Cambiar tema claro u oscuro del editor",
      unsupportedFormatNotice: "Soportados: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      exportedPrefix: "Exportado: ",
    },
    examplesCatalog: {
      pageTitle: "Ejemplos — wasmoffice",
      pageDescription:
        "14 ejemplos interactivos de DOCX, XLSX, PPTX, PDF, personalización de UI y flujos headless en Node.js.",
      heading: "Ejemplos en vivo",
      categorySelectAria: "Seleccionar categoría de ejemplo",
      thumbFinHeaders: ["Métrica", "Q1", "Q2", "Total"],
      thumbFinRows: ["Susc.", "180", "245", "425", "Lic.", "60", "95", "155", "Neto", "95", "180", "275"],
      thumbRegions: ["Este", "Sur", "Norte", "Oeste"],
    },
    workspace: {
      toggleSidebarAria: "Mostrar u ocultar directorio de ejemplos",
      casesBtn: "Casos",
      backLabel: "Volver",
      allLabel: "Todos",
      tabSwitcherAria: "Cambiar entre vista previa y código fuente",
      previewTab: "Vista previa",
      sourceTab: (count) => `Código (${count})`,
      openFile: "Abrir archivo",
      editMode: "Editar",
      viewMode: "Solo lectura",
      toggleThemeAria: "Cambiar tema",
      openPlaygroundAria: "Abrir Playground en pantalla completa",
      fullscreenAria: "Pantalla completa del navegador",
      filterPlaceholder: "Filtrar ejemplos…",
      unsupportedFormatNotice: "Soportados: .docx / .xlsx / .csv / .tsv / .pptx / .pdf",
      loadedPrefix: "Cargado: ",
      exportedPrefix: "Exportado: ",
      themePresets: {
        emerald: "Esmeralda",
        amber: "Ámbar",
        "teal-light": "Verde azulado",
        spacious: "Amplio",
      },
    },
    sourceCodeViewer: {
      copy: "Copiar",
      copied: "Copiado",
      downloadFile: "Descargar",
      downloadAll: "Descargar todo",
    },
    liveEditor: {
      editorAria: (fmt) => `Editor en vivo de ${fmt}`,
      loading: (fmt) => `Cargando ${fmt}…`,
      unsupportedBrowserError: "Este navegador no admite WasmGC",
      envNoticeBadge: "Aviso del navegador",
      envNoticeTitle: "Este navegador no admite WasmGC ni Workers",
      envNoticeBody:
        "wasmoffice prioriza Chrome / Chromium moderno. Abre esta página en Chrome o Edge para probar la edición local completa.",
      loadFailedBadge: "Error de carga",
      loadFailedHint:
        "Asegúrate de haber ejecutado bun run build y bun run website:prepare para preparar Wasm y los archivos de muestra.",
      sampleFetchFailed: (status, name) => `No se pudo cargar la muestra (HTTP ${status}): ${name}`,
      customToolbarBadge: "slots.toolbar personalizado",
      customToolbarSub: "Impulsado por EditorCommand API",
      cmdUndo: "Deshacer",
      cmdRedo: "Rehacer",
      cmdBold: "Negrita",
      cmdItalic: "Cursiva",
      cmdUnderline: "Subrayado",
      cmdSavePdf: "Guardar PDF",
      cmdSaveCopy: "Guardar copia",
    },
    docsChrome: {
      backHome: "← Inicio",
      examplesLink: "Ejemplos ↗",
      menu: "Menú",
      navigation: "Navegación",
      homeNavLabel: "Inicio",
      examplesNavLabel: "Ejemplos en vivo",
    },
  },
};

export function getUiMessages(locale: Locale): UiMessages {
  return uiByLocale[locale];
}

export function getDocsChromeMessages(locale: Locale): UiMessages["docsChrome"] {
  return uiByLocale[locale].docsChrome;
}
