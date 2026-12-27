import type { HomeMessages } from "../types";
import { integrationSnippets } from "./snippets";

export const koHomeMessages: HomeMessages = {
  metadata: {
    title: "wasmoffice — 미래를 위한 Office 엔진",
    description:
      "무의존성·임베디드·확장형·전 생태계 대응 고성능 오픈소스 Office SDK.",
  },
  nav: {
    ariaLabel: "주요 내비게이션",
    examples: "예제",
    docs: "문서",
    github: "GitHub",
    languageLabel: "언어 변경",
    currentLocale: "한국어",
    locales: [
      { code: "en", label: "English" },
      { code: "zh", label: "简体中文" },
      { code: "ja", label: "日本語" },
      { code: "ko", label: "한국어", active: true },
      { code: "es", label: "Español" },
    ],
    menuOpen: "메뉴 열기",
    menuClose: "메뉴 닫기",
  },
  hero: {
    title: "미래를 위한 Office 엔진",
    subtitle: "무의존성·임베디드·확장형·전 생태계 대응 고성능 오픈소스 Office SDK",
    primaryCta: "빠른 시작",
    installCmd: "npm i @wasmoffice/react",
    installTablistLabel: "설치 언어 선택",
    copiedLabel: "복사됨",
  },
  demo: {
    openLocalFile: "파일 열기",
    editMode: "편집",
    viewMode: "읽기 전용",
    fullscreen: "전체 화면",
    tabs: [
      {
        id: "xlsx",
        label: "XLSX 시트",
        sampleUrl: "/samples/financial-model.xlsx",
        sampleName: "financial-model.xlsx",
        playgroundHref: "/ko/playground/xlsx/financial-model/",
        accent: "#34d399",
      },
      {
        id: "docx",
        label: "DOCX 문서",
        sampleUrl: "/samples/business-report.docx",
        sampleName: "business-report.docx",
        playgroundHref: "/ko/playground/docx/business-report/",
        accent: "#60a5fa",
      },
      {
        id: "pptx",
        label: "PPTX 슬라이드",
        sampleUrl: "/samples/product-pitch.pptx",
        sampleName: "product-pitch.pptx",
        playgroundHref: "/ko/playground/pptx/product-pitch/",
        accent: "#fb923c",
      },
      {
        id: "pdf",
        label: "PDF 문서",
        sampleUrl: "/samples/architecture-brief.pdf",
        sampleName: "architecture-brief.pdf",
        playgroundHref: "/ko/playground/pdf/architecture-brief/",
        accent: "#f87171",
      },
    ],
  },
  integration: {
    heading: "익숙한 언어로,\n네이티브 Office 구축",
    subheading:
      "커스텀 UI 편집기를 임베딩하거나 서버와 네이티브 앱에서 문서를 일괄 처리하는 일 모두 한 줄 설치로 시작됩니다.",
    highlights: [
      {
        title: "몇 줄의 코드로 제품 UI에 삽입",
        description:
          "경직된 외부 iframe 대신 React, Vue, Svelte, Solid 및 Web 컴포넌트를 직접 마운트하고 툴바 슬롯과 테마를 자유롭게 구성하세요.",
      },
      {
        title: "모든 언어에서 일관된 무의존성 코어",
        description:
          "브라우저·서버·네이티브가 하나의 고성능 코어를 공유합니다. 변환 서버나 헤드리스 브라우저 없이 로컬에서 완전히 제어됩니다.",
      },
      {
        title: "확장에 강한 타입 안전 API",
        description:
          "템플릿 채우기, 수식 재계산, 포맷 변환까지 하나의 강타입 명령 API로 플러그인과 AI 워크플로를 자연스럽게 연결합니다.",
      },
    ],
    tablistLabel: "언어 및 런타임 예제 선택",
    copyInstallTitle: "클릭하여 설치 명령 복사",
    copyLabel: "복사",
    copiedLabel: "복사됨",
    snippets: integrationSnippets,
  },
  formats: {
    heading: "네 가지 포맷, 하나의 네이티브 코어",
    isoLabelSuffix: "2.5D 아이소메트릭 다이어그램",
    items: [
      {
        id: "docx",
        ext: "DOCX",
        name: "문서",
        accentColor: "#60a5fa",
        tagline: "인라인 조판, 댓글·변경 추적, 템플릿 채우기, PDF 내보내기",
        examplePath: "/ko/examples/docx/business-report/",
        docsPath: "/en/docs/formats/docx/",
      },
      {
        id: "xlsx",
        ext: "XLSX",
        name: "스프레드시트",
        accentColor: "#34d399",
        tagline: "실시간 수식 재계산, 동적 배열, 피벗 테이블, 차트 렌더링",
        examplePath: "/ko/examples/xlsx/financial-model/",
        docsPath: "/en/docs/formats/xlsx/",
      },
      {
        id: "pptx",
        ext: "PPTX",
        name: "프레젠테이션",
        accentColor: "#fb923c",
        tagline: "마스터 레이아웃 상속, 벡터 도형 편집, 슬라이드 쇼 재생",
        examplePath: "/ko/examples/pptx/product-pitch/",
        docsPath: "/en/docs/formats/pptx/",
      },
      {
        id: "pdf",
        ext: "PDF",
        name: "문서",
        accentColor: "#f87171",
        tagline: "전문 검색, 페이지 편집, 실제 마스킹(삭제), Office 변환",
        examplePath: "/ko/examples/pdf/architecture-brief/",
        docsPath: "/en/docs/formats/pdf/",
      },
    ],
  },
  features: {
    heading: "개발자를 위한 완전한 기능 매트릭스",
    subheading:
      "조판·렌더링 엔진, Headless SDK부터 플러그인 확장, 실시간 협업, Agent 도구까지 문서 전 수명주기를 아우릅니다.",
    items: [
      {
        id: "layout",
        title: "통합 조판·렌더링 엔진",
        description:
          "자체 크로스 플랫폼 레이아웃과 글리프 셰이핑으로 브라우저 Canvas와 오프라인 래스터 출력을 완벽히 일치시킵니다.",
        accentColor: "#69ecbf",
      },
      {
        id: "headless",
        title: "Headless SDK",
        description:
          "DOM과 브라우저 없이 서버, Worker, 네이티브 프로세스에서 문서 파싱·편집·계산·내보내기를 일괄 실행합니다.",
        accentColor: "#38bdf8",
      },
      {
        id: "components",
        title: "슬롯과 멀티 환경 UI",
        description:
          "Shadow DOM으로 격리된 기본 UI, React 컴포넌트, Web Components로 커스텀 툴바와 테마를 자유롭게 적용합니다.",
        accentColor: "#60a5fa",
      },
      {
        id: "formula",
        title: "수식 및 데이터 분석 엔진",
        description:
          "동적 배열, 시트 간 의존 재계산, 피벗 테이블, 조건부 서식, Goal Seek 및 커스텀 함수 평가를 지원합니다.",
        accentColor: "#34d399",
      },
      {
        id: "streaming",
        title: "스트리밍 대용량 처리와 복구",
        description:
          "HTTP Range 읽기, 백만 행 희소 시트 부분 편집, 페이지 뷰포트 재사용 및 Worker 충돌 리플레이 복구를 지원합니다.",
        accentColor: "#2dd4bf",
      },
      {
        id: "plugins",
        title: "원자적 트랜잭션과 플러그인",
        description:
          "여러 작업을 원자 단위로 커밋·실행 취소하며 플러그인 등록, 커스텀 임베드, 무손실 폴백 읽고 쓰기를 제공합니다.",
        accentColor: "#fb923c",
      },
      {
        id: "ai",
        title: "AI 리뷰 및 MCP 도구",
        description:
          "CLI와 MCP 권한 도구를 기본 제공해 문서 감사, 변경 드라이런, 승인 후 원자적 반영을 지원합니다.",
        accentColor: "#c084fc",
      },
      {
        id: "collab",
        title: "실시간 협업 및 오프라인 병합",
        description:
          "트랜잭션 로그 동기화, 재연결 복구, 오프라인 동시 병합으로 협업 맥락과 개인 실행 취소 스택을 유지합니다.",
        accentColor: "#f59e0b",
      },
      {
        id: "formats",
        title: "포맷 변환 및 확장 임포터",
        description:
          "DOCX / XLSX / PPTX / PDF 양방향 변환과 인쇄급 내보내기에 더해 Markdown, HTML 등 임포터를 확장할 수 있습니다.",
        accentColor: "#a78bfa",
      },
      {
        id: "diff",
        title: "문서 비교 및 변경 추적",
        description:
          "구조적 차이를 정밀하게 추출하고 변경 내용 추적, 댓글 스레드, 콘텐츠 컨트롤을 완벽히 지원합니다.",
        accentColor: "#818cf8",
      },
      {
        id: "security",
        title: "실제 마스킹과 전자 서명",
        description:
          "단순 덮기 대신 민감한 텍스트와 이미지를 물리적으로 제거하며 PDF 서명 검증 범위 검사와 증분 서명을 지원합니다.",
        accentColor: "#f87171",
      },
      {
        id: "providers",
        title: "호스트 Provider 생태계",
        description:
          "OCR 검색화, 문법 교정, 인용 관리, 호스팅 폰트 자산을 유연하게 연결하는 표준 Provider 인터페이스를 제공합니다.",
        accentColor: "#f472b6",
      },
    ],
  },
  cta: {
    heading: "미래를 위한 Office 엔진",
    subheading: "무의존성·임베디드·확장형·전 생태계 대응 고성능 오픈소스 Office SDK",
    primaryLabel: "빠른 시작",
    secondaryLabel: "예제",
  },
  footer: {
    tagline: "무의존성·임베디드·확장형·전 생태계 대응 고성능 오픈소스 Office SDK",
    columns: [
      {
        title: "제품",
        links: [
          { label: "라이브 예제", href: "/ko/examples/" },
          { label: "DOCX 문서", href: "/ko/examples/docx/business-report/" },
          { label: "XLSX 시트", href: "/ko/examples/xlsx/financial-model/" },
          { label: "PPTX 슬라이드", href: "/ko/examples/pptx/product-pitch/" },
          { label: "PDF 문서", href: "/ko/examples/pdf/architecture-brief/" },
        ],
      },
      {
        title: "개발자",
        links: [
          { label: "빠른 시작", href: "/en/docs/get-started/" },
          { label: "React SDK", href: "/en/docs/sdks/react/" },
          { label: "Node.js SDK", href: "/en/docs/sdks/node/" },
          { label: "CLI", href: "/en/docs/sdks/cli/" },
          { label: "다국어 바인딩", href: "/en/docs/sdks/bindings/" },
          { label: "호환성과 한계", href: "/en/docs/reference/compatibility/" },
        ],
      },
      {
        title: "오픈소스",
        links: [
          { label: "GitHub", href: "https://github.com/elliothux/wasmoffice" },
          { label: "패키지 색인", href: "/en/docs/reference/packages/" },
          { label: "아키텍처", href: "/en/docs/reference/architecture/" },
        ],
      },
    ],
    copyright: "© 2026 wasmoffice · Apache-2.0",
  },
};
