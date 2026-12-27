import type { ExampleLocaleBundle } from "./types";

export const jaExampleBundle: ExampleLocaleBundle = {
  categories: {
    all: { label: "すべて", description: "4 形式・UI カスタマイズ・ヘッドレス一括処理" },
    docx: { label: "DOCX 文書", description: "レポート、契約書テンプレート、新規作成" },
    xlsx: { label: "XLSX 表計算", description: "財務モデル、数式再計算、売上集計" },
    pptx: { label: "PPTX スライド", description: "製品ピッチと振り返り資料" },
    pdf: { label: "PDF 文書", description: "検索、ページ整理、墨消しチェック" },
    sdk: { label: "SDK・UI 拡張", description: "slots カスタマイズと CSS 変数テーマ" },
    headless: { label: "ヘッドレス", description: "ローカルファイル展開と Node.js 一括処理" },
  },
  cases: {
    "docx/business-report": {
      title: "製品アーキテクチャ白書",
      summary: "複数段落の DOCX 文書。インライン編集、IME 入力、Undo/Redo、同一レイアウト PDF 出力に対応。",
      tags: ["DOCX", "CJK 組版", "PDF 出力"],
      metrics: "WasmGC ローカル描画 · アップロードなし",
      whatToTry: [
        "本文へ直接入力し、カーソルと改ページがリアルタイムに更新されるのを確認してください。",
        "上部ツールバーで太字・サイズ・元に戻す/やり直しを試してください。",
        "PDF を書き出し、DevTools Network で外部送信が発生していないことを確認できます。",
      ],
    },
    "docx/contract-review": {
      title: "業務委託契約テンプレートと校閲",
      summary: "Node.js SDK の fillTemplate で差し込んだ文書をブラウザ上で引き続き校閲・編集します。",
      tags: ["テンプレート", "コメント校閲", "相互往復"],
      metrics: "Node 生成 → Web 編集",
      whatToTry: [
        "契約者名や契約番号などの差し込み項目を確認し、条文を追記してみてください。",
        "閲覧のみモードへ切り替え、編集操作が確実にブロックされるか試してください。",
        "保存した DOCX を LibreOffice や Word で開いて再現性を確認できます。",
      ],
    },
    "docx/blank-editor": {
      title: "新規空白 DOCX 文書",
      summary: "blank: true を指定してテンプレート取得なしで空の OOXML 文書をブラウザ内で初期化します。",
      tags: ["新規作成", "OOXML", "オフライン"],
      metrics: "サンプル要求ゼロ · コア直接生成",
      whatToTry: [
        "複数の段落を入力し、見出しスタイルを適用してみてください。",
        "ネイティブの .docx バイト列としてローカルに保存します。",
        "テーマを切り替えても紙面の色が影響を受けないことを確認してください。",
      ],
    },
    "xlsx/financial-model": {
      title: "SaaS 四半期財務モデル",
      summary: "購読売上・費用・純利益・SUM / AVERAGE・利益率の数式を含む実践的なスプレッドシートです。",
      tags: ["数式再計算", "財務モデル", "差分描画"],
      metrics: "数式依存チェーン · 即時再計算",
      whatToTry: [
        "B4 の 180 を 300 に変更し、B6・B8・F4・F6・F8・F10 が連動して再計算されるか確認してください。",
        "F10 を選択し、数式バーの =F8/F6 を確認してください。",
        "XLSX コピーを保存し、計算結果と数式の両方が保持されることを試してください。",
      ],
    },
    "xlsx/sales-analysis": {
      title: "地域別四半期売上達成分析",
      summary: "目標・実績・達成率の自動計算を備え、BI や管理画面への組み込みに適した表計算例です。",
      tags: ["運用レポート", "達成率数式", "XLSX → PDF"],
      metrics: "計算ロジックとビューの分離",
      whatToTry: [
        "実績セル (C4:C7) を編集して達成率 (D4:D7) と合計行の変化を確認してください。",
        "空きセルに =MAX(C4:C7) などの数式を入力して即時評価を試してください。",
        "閲覧のみモードで保護されたレポート表示を確認してください。",
      ],
    },
    "xlsx/blank-workbook": {
      title: "新規空白ワークブック",
      summary: "blank: true でブラウザ Worker 内に空の XLSX ワークブックを瞬時に生成します。",
      tags: ["新規作成", "数式エンジン", "OffscreenCanvas"],
      metrics: "純粋ブラウザコア生成",
      whatToTry: [
        "A1・A2 に数値を入力し、A3 に =SUM(A1:A2) を入力して確定してください。",
        "シートの追加や名前変更と Undo/Redo を試してください。",
        "ローカルの .csv / .tsv を開いてインポート挙動を比較できます。",
      ],
    },
    "pptx/product-pitch": {
      title: "製品ピッチスライド編集",
      summary: "独立した pptx.wasm エンジンを遅延ロードし、マスター・図形編集・再生・PDF 出力に対応します。",
      tags: ["マスター継承", "図形編集", "スライドショー"],
      metrics: "独立 pptx.wasm オンデマンド読込",
      whatToTry: [
        "スライドを追加し、図形やテキストボックスを配置して移動・リサイズしてください。",
        "上部の「ファイルを開く」から手元の .pptx を読み込んで編集できます。",
        "静的 PDF へ書き出し、レイアウトと重なり順を確認してください。",
      ],
    },
    "pptx/quarterly-review": {
      title: "開発四半期レビュー資料",
      summary: "スライド管理、Undo/Redo、ローカル保存、オブジェクト操作ロックを実演します。",
      tags: ["ページ管理", "PPTX → PDF", "ローカル保存"],
      metrics: "Worker オフスクリーン縮小画像キャッシュ",
      whatToTry: [
        "ツールバーからテーマやテキスト・図形を挿入して編集してみてください。",
        "編集後にサムネイルがアイドル時に非同期更新されるのを確認してください。",
        "全画面 Playground に切り替えて集中編集できます。",
      ],
    },
    "pdf/architecture-brief": {
      title: "設計概要 PDF 閲覧・検索",
      summary: "同一コアで DOCX から書き出された PDF。元座標描画、全文検索、ページ回転、注釈に対応します。",
      tags: ["元オブジェクト図", "全文検索", "ページ回転"],
      metrics: "DOCX → PDF 同一コア出力",
      whatToTry: [
        "検索から MoonBit や WasmGC などの語句を検索してみてください。",
        "ページの回転や注釈追加を行い、局所トランザクション編集を体験してください。",
        "サーバーなしで更新後の PDF をローカル保存できます。",
      ],
    },
    "pdf/release-checklist": {
      title: "リリース・完全墨消しチェックリスト",
      summary: "注釈・ページ整理・内部データを物理削除する完全墨消し（Redaction）フローを示します。",
      tags: ["完全墨消し", "注釈", "ページ整理"],
      metrics: "独立サニタイズ出力パス",
      whatToTry: [
        "サンプルのメールアドレス demo@example.invalid を選択して注釈を試してください。",
        "ページ整理パネルから回転や並べ替え操作を確認してください。",
        "手元の複数ページ PDF を開いて検索と描画速度を試せます。",
      ],
    },
    "sdk/custom-toolbar-slots": {
      title: "slots.toolbar カスタマイズ",
      summary: "iframe 不要。slots.toolbar で既定ツールバーを差し替え、EditorCommand API で直接操作します。",
      tags: ["slots", "非 iframe", "コマンド購読"],
      metrics: "合成可能な React 19 シェル",
      whatToTry: [
        "エメラルド色の独自ツールバーボタンから太字・斜体・元に戻す・保存を実行してください。",
        "「ソース」タブで slots.toolbar の実装全体を確認できます。",
        "編集領域と独自ツールバーが同じ ShadowRoot とセッションを共有します。",
      ],
    },
    "sdk/custom-theme-vars": {
      title: "CSS 変数による動的テーマ変更",
      summary: "ホスト要素に --wasmoffice-editor-* 変数を渡すだけで、Tailwind 不要で配色と密度を変更できます。",
      tags: ["Shadow DOM", "CSS 変数", "スタイル隔離"],
      metrics: "UI テーマは文書本来の色を保持",
      whatToTry: [
        "上部のプリセット（エメラルド / アンバー / ティール / ゆったり）を切り替えてみてください。",
        "シートの配色はそのままに、エディタ外枠だけが変化することを確認してください。",
        "「ソース」タブで変数一覧を確認できます。",
      ],
    },
    "headless/local-exchange": {
      title: "ローカルファイル即座オープン・変換",
      summary: "任意の .docx / .xlsx / .pptx / .pdf をドラッグ＆ドロップし、アップロードなしで解析・編集・保存します。",
      badge: "ローカル",
      tags: ["ドラッグ＆ドロップ", "自動判別", "プライバシー"],
      metrics: "ファイルはブラウザ外に出ません",
      whatToTry: [
        "DevTools Network を開き、アップロード通信が発生しないことを確認してください。",
        "ローカルの DOCX / XLSX / CSV / PPTX / PDF をドロップすると専用エンジンへ自動切替します。",
        "編集後に保存をクリックしてローカルへ直接ダウンロードできます。",
      ],
    },
    "headless/node-batch": {
      title: "Node.js >=24 ヘッドレス一括処理・PDF 出力",
      summary: "ヘッドレスブラウザも LibreOffice も不要。Node.js プロセス内で差し込み・再計算・PDF 書き出しを実行します。",
      tags: ["Node 24+ ESM", "UI なし", "一括処理"],
      metrics: "ブラウザと同一の WasmGC エンジン",
      whatToTry: [
        "「ソース」タブから 4 形式対応の Node.js >=24 ESM スクリプトをコピーしてください。",
        "プレビューでこのスクリプトが生成した財務モデルをそのまま操作できます。",
        "Node.js SDK ドキュメントで Worker プールとストリーム保存を確認できます。",
      ],
    },
  },
};
