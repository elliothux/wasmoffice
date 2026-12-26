import type { ExampleLocaleBundle } from "./types";

export const koExampleBundle: ExampleLocaleBundle = {
  categories: {
    all: { label: "전체 예제", description: "4가지 포맷, UI 커스터마이징 및 헤드리스 배치" },
    docx: { label: "DOCX 문서", description: "보고서, 계약서 템플릿 및 빈 문서" },
    xlsx: { label: "XLSX 시트", description: "재무 모델, 수식 재계산 및 매출 요약" },
    pptx: { label: "PPTX 슬라이드", description: "제품 피치 및 분기 회고 자료" },
    pdf: { label: "PDF 문서", description: "검색, 페이지 정리 및 마스킹 검증" },
    sdk: { label: "SDK & UI", description: "slots 슬롯 및 CSS 변수 테마" },
    headless: { label: "헤드리스", description: "로컬 파일 열기 및 Node.js 배치 처리" },
  },
  cases: {
    "docx/business-report": {
      title: "제품 아키텍처 및 성능 백서",
      summary: "다단락 DOCX 문서로 인라인 편집, IME 입력, 실행 취소/다시 실행 및 동일 레이아웃 PDF 내보내기를 지원합니다.",
      tags: ["DOCX", "CJK 조판", "PDF 내보내기"],
      metrics: "로컬 WasmGC 렌더링 · 업로드 없음",
      whatToTry: [
        "본문에 직접 텍스트를 입력해 커서와 페이지 나눔이 실시간 갱신되는지 확인하세요.",
        "상단 툴바에서 굵게, 글꼴 크기, 실행 취소를 새로고침 없이 테스트하세요.",
        "PDF로 내보내고 DevTools Network에서 파일 전송이 없는지 확인하세요.",
      ],
    },
    "docx/contract-review": {
      title: "서비스 계약 템플릿 및 검토",
      summary: "Node.js SDK의 fillTemplate로 생성된 문서를 브라우저에서 바로 주석과 수정으로 이어갑니다.",
      tags: ["템플릿 채우기", "댓글·수정", "왕복 편집"],
      metrics: "Node 생성 → Web 편집 왕복",
      whatToTry: [
        "채워진 계약자명과 계약 번호 필드를 확인하고 본문 조항을 수정해 보세요.",
        "읽기 전용 모드로 전환해 편집 명령이 차단되는지 확인하세요.",
        "수정된 DOCX를 저장해 LibreOffice나 Word에서 열어 호환성을 확인하세요.",
      ],
    },
    "docx/blank-editor": {
      title: "새 빈 DOCX 문서",
      summary: "blank: true 옵션으로 템플릿 다운로드 없이 브라우저 코어에서 빈 OOXML 문서를 초기화합니다.",
      tags: ["빈 문서", "OOXML", "오프라인"],
      metrics: "샘플 요청 없음 · 코어 직접 생성",
      whatToTry: [
        "여러 단락을 입력하고 제목 스타일을 적용해 보세요.",
        "네이티브 .docx 바이트 스트림으로 디스크에 저장하세요.",
        "테마를 바꿔도 문서 용지 색상이 유지되는지 확인하세요.",
      ],
    },
    "xlsx/financial-model": {
      title: "SaaS 분기 재무 모델",
      summary: "구독 매출, 비용, 순이익, SUM / AVERAGE 및 이익률 수식을 포함한 실제 스프레드시트 모델입니다.",
      tags: ["수식 재계산", "재무 모델", "부분 다시 그리기"],
      metrics: "다중 수식 의존성 · 실시간 재계산",
      whatToTry: [
        "B4(180)를 300으로 바꾸면 B6, B8, F4, F6, F8, F10이 자동 갱신되는지 확인하세요.",
        "F10을 클릭해 수식 입력줄의 =F8/F6 표현식을 확인하세요.",
        "XLSX 사본을 저장해 계산 값과 수식이 모두 유지되는지 확인하세요.",
      ],
    },
    "xlsx/sales-analysis": {
      title: "지역별 분기 매출 달성 분석",
      summary: "지역 목표, 실적 및 달성률 자동 계산 수식을 갖춘 BI·운영 대시보드용 예제입니다.",
      tags: ["운영 리포트", "달성률 수식", "XLSX → PDF"],
      metrics: "계산 엔진과 뷰 분리",
      whatToTry: [
        "실적 셀(C4:C7)을 수정해 달성률(D4:D7)과 합계 행 변화를 확인하세요.",
        "빈 셀에 =MAX(C4:C7) 같은 새 수식을 입력해 즉시 평가를 테스트하세요.",
        "읽기 전용 모드로 잠긴 리포트 미리보기를 체험하세요.",
      ],
    },
    "xlsx/blank-workbook": {
      title: "새 빈 통합 문서",
      summary: "blank: true로 브라우저 Worker 안에서 빈 XLSX 통합 문서를 즉시 초기화합니다.",
      tags: ["빈 통합 문서", "수식 엔진", "OffscreenCanvas"],
      metrics: "순수 브라우저 코어 생성",
      whatToTry: [
        "A1, A2에 숫자를 입력하고 A3에 =SUM(A1:A2)를 입력해 보세요.",
        "시트 추가 및 이름 변경과 실행 취소/다시 실행을 테스트하세요.",
        "로컬 .csv 또는 .tsv 파일을 열어 구분 텍스트 가져오기를 비교하세요.",
      ],
    },
    "pptx/product-pitch": {
      title: "제품 피치 덱 편집기",
      summary: "독립 pptx.wasm 엔진을 필요 시 로드해 마스터 레이아웃, 도형 편집, 슬라이드 쇼 및 PDF 출력을 지원합니다.",
      tags: ["마스터 상속", "도형 편집", "슬라이드 쇼"],
      metrics: "독립 pptx.wasm 지연 로드",
      whatToTry: [
        "슬라이드를 추가하고 도형이나 텍스트 상자를 배치해 크기와 위치를 조정하세요.",
        "상단 파일 열기로 보유한 .pptx 파일을 로컬에서 열어 편집해 보세요.",
        "정적 PDF로 내보내 레이아웃과 레이어 순서를 확인하세요.",
      ],
    },
    "pptx/quarterly-review": {
      title: "엔지니어링 분기 회고 자료",
      summary: "슬라이드 관리, 실행 취소/다시 실행, 로컬 저장 및 개체 잠금 동작을 시연합니다.",
      tags: ["페이지 관리", "PPTX → PDF", "로컬 저장"],
      metrics: "Worker 오프스크린 썸네일 캐시",
      whatToTry: [
        "툴바에서 테마를 바꾸고 텍스트와 도형을 삽입하세요.",
        "편집 후 유휴 시간에 좌측 썸네일이 비동기로 갱신되는지 보세요.",
        "전체 화면 Playground로 집중 편집 환경을 열어보세요.",
      ],
    },
    "pdf/architecture-brief": {
      title: "아키텍처 요약 PDF 뷰어 및 검색",
      summary: "동일 코어로 DOCX에서 내보낸 PDF로 원본 좌표 렌더링, 전문 검색, 페이지 정리 및 주석을 지원합니다.",
      tags: ["원본 객체 그래프", "전문 검색", "페이지 회전"],
      metrics: "DOCX → PDF 동일 코어 출력",
      whatToTry: [
        "검색 기능으로 MoonBit 또는 WasmGC 키워드를 찾아보세요.",
        "페이지를 회전하거나 주석을 추가해 로컬 트랜잭션 수정을 경험하세요.",
        "서버 개입 없이 수정된 PDF를 바로 다운로드하세요.",
      ],
    },
    "pdf/release-checklist": {
      title: "보안 릴리스 및 마스킹 체크리스트",
      summary: "주석, 페이지 정리 및 내부 데이터를 물리적으로 제거하는 실제 마스킹(Redaction) 흐름을 시연합니다.",
      tags: ["실제 마스킹", "주석", "페이지 정리"],
      metrics: "전용 정제 출력 경로",
      whatToTry: [
        "예제 이메일 demo@example.invalid를 찾아 텍스트 선택과 마크업을 테스트하세요.",
        "페이지 정리 패널에서 회전과 순서 변경을 확인하세요.",
        "로컬의 다중 페이지 PDF를 열어 로딩 및 검색 속도를 테스트하세요.",
      ],
    },
    "sdk/custom-toolbar-slots": {
      title: "slots.toolbar 커스텀 툴바",
      summary: "iframe 없이 slots.toolbar로 기본 툴바를 교체하고 EditorCommand API로 코어 명령을 직접 실행합니다.",
      tags: ["slots", "비 iframe", "명령 구독"],
      metrics: "조합 가능한 React 19 셸",
      whatToTry: [
        "상단 에메랄드 커스텀 툴바 버튼(굵게, 기울임, 실행 취소, 저장)을 눌러보세요.",
        "소스 탭으로 전환해 slots.toolbar 전체 코드를 확인하세요.",
        "편집 영역과 커스텀 툴바가 하나의 ShadowRoot와 세션을 공유합니다.",
      ],
    },
    "sdk/custom-theme-vars": {
      title: "CSS 변수 동적 테마",
      summary: "호스트 컨테이너의 --wasmoffice-editor-* CSS 변수만으로 Tailwind 없이 색상과 밀도를 변경합니다.",
      tags: ["Shadow DOM", "CSS 변수", "스타일 격리"],
      metrics: "UI 테마가 문서 색상을 보존",
      whatToTry: [
        "상단 프리셋(에메랄드 / 앰버 / 틸 라이트 / 여유롭게)을 실시간으로 전환하세요.",
        "시트 셀 색상은 그대로 유지되고 외곽 셸만 바뀌는지 확인하세요.",
        "소스 탭에서 전체 CSS 변수 목록을 확인하세요.",
      ],
    },
    "headless/local-exchange": {
      title: "로컬 파일 열기 및 변환기",
      summary: "로컬 .docx, .xlsx, .pptx, .pdf 파일을 드롭해 업로드 없이 브라우저 WasmGC 안에서 편집·저장합니다.",
      badge: "로컬",
      tags: ["드래그 앤 드롭", "자동 감지", "개인정보 보호"],
      metrics: "파일이 브라우저를 떠나지 않음",
      whatToTry: [
        "DevTools Network를 열어 파일 업로드 요청이 없는지 확인하세요.",
        "로컬 DOCX, XLSX, CSV, PPTX, PDF를 드롭해 포맷별 엔진 자동 전환을 보세요.",
        "편집 후 저장을 눌러 디스크로 바로 내려받으세요.",
      ],
    },
    "headless/node-batch": {
      title: "Node.js >=24 헤드리스 배치 및 PDF 출력",
      summary: "헤드리스 브라우저와 LibreOffice 없이 Node.js 프로세스에서 템플릿 채우기·재계산·PDF 내보내기를 수행합니다.",
      tags: ["Node 24+ ESM", "UI 없음", "배치 처리"],
      metrics: "브라우저와 동일한 WasmGC 엔진",
      whatToTry: [
        "소스 탭에서 4가지 포맷을 다루는 Node.js >=24 ESM 스크립트를 복사하세요.",
        "미리보기에서 이 스크립트로 만든 재무 모델을 직접 조작하세요.",
        "문서의 Node.js SDK 장에서 Worker 풀과 스트리밍 저장을 확인하세요.",
      ],
    },
  },
};
