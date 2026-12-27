import type { HomeMessages } from "../types";
import { integrationSnippets } from "./snippets";

export const jaHomeMessages: HomeMessages = {
  metadata: {
    title: "wasmoffice — 次世代の Office エンジン",
    description:
      "ゼロ依存・組み込み可能・拡張自在・あらゆる環境に対応する高性能オープンソース Office SDK。",
  },
  nav: {
    ariaLabel: "メインナビゲーション",
    examples: "サンプル",
    docs: "ドキュメント",
    github: "GitHub",
    languageLabel: "言語を切り替え",
    currentLocale: "日本語",
    locales: [
      { code: "en", label: "English" },
      { code: "zh", label: "简体中文" },
      { code: "ja", label: "日本語", active: true },
      { code: "ko", label: "한국어" },
      { code: "es", label: "Español" },
    ],
    menuOpen: "メニューを開く",
    menuClose: "メニューを閉じる",
  },
  hero: {
    title: "次世代の Office エンジン",
    subtitle:
      "ゼロ依存・組み込み可能・拡張自在・あらゆる環境に対応する高性能オープンソース Office SDK",
    primaryCta: "クイックスタート",
    installCmd: "npm i @wasmoffice/react",
    installTablistLabel: "インストール言語を選択",
    copiedLabel: "コピーしました",
  },
  demo: {
    openLocalFile: "ファイルを開く",
    editMode: "編集",
    viewMode: "閲覧のみ",
    fullscreen: "全画面",
    tabs: [
      {
        id: "xlsx",
        label: "XLSX 表計算",
        sampleUrl: "/samples/financial-model.xlsx",
        sampleName: "financial-model.xlsx",
        playgroundHref: "/ja/playground/xlsx/financial-model/",
        accent: "#34d399",
      },
      {
        id: "docx",
        label: "DOCX 文書",
        sampleUrl: "/samples/business-report.docx",
        sampleName: "business-report.docx",
        playgroundHref: "/ja/playground/docx/business-report/",
        accent: "#60a5fa",
      },
      {
        id: "pptx",
        label: "PPTX スライド",
        sampleUrl: "/samples/product-pitch.pptx",
        sampleName: "product-pitch.pptx",
        playgroundHref: "/ja/playground/pptx/product-pitch/",
        accent: "#fb923c",
      },
      {
        id: "pdf",
        label: "PDF 文書",
        sampleUrl: "/samples/architecture-brief.pdf",
        sampleName: "architecture-brief.pdf",
        playgroundHref: "/ja/playground/pdf/architecture-brief/",
        accent: "#f87171",
      },
    ],
  },
  integration: {
    heading: "使い慣れた言語で、\nOffice をネイティブ構築",
    subheading:
      "カスタマイズ可能な UI エディタの組み込みも、サーバーやネイティブアプリでの一括処理も、1 行のインストールで始まります。",
    highlights: [
      {
        title: "数行のコードで製品 UI に統合",
        description:
          "硬直した iframe をやめ、React・Vue・Svelte・Solid や Web コンポーネントを直接マウント。ツールバーのスロットやテーマを自由に設計できます。",
      },
      {
        title: "全言語で一貫、外部依存ゼロ",
        description:
          "ブラウザ・サーバー・ネイティブが単一の高性能コアを共有。変換サーバーやヘッドレスブラウザは不要で、データは手元に残ります。",
      },
      {
        title: "型安全な API で将来へ拡張",
        description:
          "テンプレート差し込みから数式再計算・形式変換まで、統一された型付きコマンド API がプラグインと AI ワークフローをつなぎます。",
      },
    ],
    tablistLabel: "言語とランタイムの例を選択",
    copyInstallTitle: "クリックしてインストールコマンドをコピー",
    copyLabel: "コピー",
    copiedLabel: "コピーしました",
    snippets: integrationSnippets,
  },
  formats: {
    heading: "4 つの形式を、ひとつのコアで",
    isoLabelSuffix: "2.5D アイソメトリック図",
    items: [
      {
        id: "docx",
        ext: "DOCX",
        name: "文書",
        accentColor: "#60a5fa",
        tagline: "インライン組版、コメント校閲、テンプレート差し込み、PDF 出力",
        examplePath: "/ja/examples/docx/business-report/",
        docsPath: "/en/docs/formats/docx/",
      },
      {
        id: "xlsx",
        ext: "XLSX",
        name: "表計算",
        accentColor: "#34d399",
        tagline: "リアルタイム再計算、動的配列、ピボット、チャート描画",
        examplePath: "/ja/examples/xlsx/financial-model/",
        docsPath: "/en/docs/formats/xlsx/",
      },
      {
        id: "pptx",
        ext: "PPTX",
        name: "スライド",
        accentColor: "#fb923c",
        tagline: "マスター継承、ベクター図形編集、スライドショー再生",
        examplePath: "/ja/examples/pptx/product-pitch/",
        docsPath: "/en/docs/formats/pptx/",
      },
      {
        id: "pdf",
        ext: "PDF",
        name: "文書",
        accentColor: "#f87171",
        tagline: "全文検索、ページ編集、完全墨消し、Office 形式変換",
        examplePath: "/ja/examples/pdf/architecture-brief/",
        docsPath: "/en/docs/formats/pdf/",
      },
    ],
  },
  features: {
    heading: "開発者のための完全な機能マトリクス",
    subheading:
      "組版・描画エンジンから Headless SDK、プラグイン拡張、リアルタイム共同編集、Agent ツールまで網羅します。",
    items: [
      {
        id: "layout",
        title: "統一組版・描画エンジン",
        description:
          "クロスプラットフォームの組版とグリフシェイピングにより、ブラウザ Canvas とオフライン描画で完全に一致した出力を得られます。",
        accentColor: "#69ecbf",
      },
      {
        id: "headless",
        title: "Headless SDK",
        description:
          "DOM やブラウザ不要。サーバー、Worker、ネイティブプロセスで解析・編集・計算・書き出しを一括実行できます。",
        accentColor: "#38bdf8",
      },
      {
        id: "components",
        title: "スロットとマルチ環境 UI",
        description:
          "Shadow DOM で隔離された標準 UI、React コンポーネント、Web Components を提供し、ツールバーやテーマを自在に差し替え可能です。",
        accentColor: "#60a5fa",
      },
      {
        id: "formula",
        title: "数式・データ分析エンジン",
        description:
          "動的配列、シート間依存再計算、ピボットテーブル、条件付き書式、Goal Seek、カスタム関数評価に対応します。",
        accentColor: "#34d399",
      },
      {
        id: "streaming",
        title: "ストリーミングと障害復旧",
        description:
          "HTTP Range 読み込み、百万行規模のスパース編集、ページ単位のビューポート再利用、Worker 再起動リプレイ復旧を備えます。",
        accentColor: "#2dd4bf",
      },
      {
        id: "plugins",
        title: "アトミック処理とプラグイン",
        description:
          "複数操作を原子的にコミット・Undo。プラグイン登録や独自埋め込み、未導入時の劣化なき保持読み書きに対応します。",
        accentColor: "#fb923c",
      },
      {
        id: "ai",
        title: "AI レビューと MCP ツール",
        description:
          "CLI と MCP 権限ツールを標準提供。課題監査、変更ドライラン、人間承認後の原子的反映をサポートします。",
        accentColor: "#c084fc",
      },
      {
        id: "collab",
        title: "リアルタイム共同編集と統合",
        description:
          "トランザクションログ同期、再接続復旧、オフライン並行マージにより、共有文脈と個人の Undo 履歴を維持します。",
        accentColor: "#f59e0b",
      },
      {
        id: "formats",
        title: "相互変換と拡張インポータ",
        description:
          "DOCX / XLSX / PPTX / PDF の双方向変換と印刷品質書き出しに加え、Markdown や HTML などのインポータを拡張できます。",
        accentColor: "#a78bfa",
      },
      {
        id: "diff",
        title: "文書比較と変更履歴",
        description:
          "構造差分を精密に抽出し、変更履歴の追跡、コメントスレッド、コンテンツコントロールを完全にサポートします。",
        accentColor: "#818cf8",
      },
      {
        id: "security",
        title: "完全墨消しと電子署名",
        description:
          "表面を覆うのではなく機密テキストや画像を物理削除。PDF 署名検証範囲チェックとホスト署名器による増分署名に対応します。",
        accentColor: "#f87171",
      },
      {
        id: "providers",
        title: "ホスト Provider とエコシステム",
        description:
          "OCR 検索可能化、文法校正、引用管理、フォント配信を柔軟に接続できる標準 Provider インターフェースを提供します。",
        accentColor: "#f472b6",
      },
    ],
  },
  cta: {
    heading: "次世代の Office エンジン",
    subheading:
      "ゼロ依存・組み込み可能・拡張自在・あらゆる環境に対応する高性能オープンソース Office SDK",
    primaryLabel: "クイックスタート",
    secondaryLabel: "サンプル",
  },
  footer: {
    tagline:
      "ゼロ依存・組み込み可能・拡張自在・あらゆる環境に対応する高性能オープンソース Office SDK",
    columns: [
      {
        title: "プロダクト",
        links: [
          { label: "オンラインサンプル", href: "/ja/examples/" },
          { label: "DOCX 文書", href: "/ja/examples/docx/business-report/" },
          { label: "XLSX 表計算", href: "/ja/examples/xlsx/financial-model/" },
          { label: "PPTX スライド", href: "/ja/examples/pptx/product-pitch/" },
          { label: "PDF 文書", href: "/ja/examples/pdf/architecture-brief/" },
        ],
      },
      {
        title: "開発者",
        links: [
          { label: "クイックスタート", href: "/en/docs/get-started/" },
          { label: "React SDK", href: "/en/docs/sdks/react/" },
          { label: "Node.js SDK", href: "/en/docs/sdks/node/" },
          { label: "CLI", href: "/en/docs/sdks/cli/" },
          { label: "多言語バインディング", href: "/en/docs/sdks/bindings/" },
          { label: "互換性と制限", href: "/en/docs/reference/compatibility/" },
        ],
      },
      {
        title: "オープンソース",
        links: [
          { label: "GitHub", href: "https://github.com/elliothux/wasmoffice" },
          { label: "パッケージ索引", href: "/en/docs/reference/packages/" },
          { label: "アーキテクチャ", href: "/en/docs/reference/architecture/" },
        ],
      },
    ],
    copyright: "© 2026 wasmoffice · Apache-2.0",
  },
};
