# EPL 신규생 전자동의서 (epl-consent)

[동백 제1캠퍼스] 2026 신규생 정보 및 개인정보 동의서를 학부모가 휴대폰에서 작성·서명·제출하고,
서명된 동의서를 PDF로 보관할 수 있는 단일 HTML 페이지입니다.

- 라이브 주소: https://ahyoungkim0802-web.github.io/epl-concent/
- 파일: `index.html` (외부 라이브러리 없음, Pretendard 웹폰트만 CDN 사용)
- 미리보기 이미지·인쇄본 샘플: `preview/` (작업 폴더에만 있고 저장소에는 포함하지 않음)

## 제출 경로

- Google Form `[동백 제1캠퍼스] 2026 신규생 정보 및 개인정보 동의서`
  - formId: `1PivzE3wRUfXXpyK8xdqDuwD7h2qUKCFqPtU_Ga2cWtg`
  - 응답 엔드포인트: `https://docs.google.com/forms/d/e/1FAIpQLSfQbdmx_k6WRX65HU_PKpEkxI9hoxi8-04jTIIgQvFVoRcJEg/formResponse`
- 페이지는 `FormData` + `fetch(..., { mode: 'no-cors' })` 로 **기존 구글폼에 그대로 응답을 기록**합니다.
  (별도 서버·시트 없음. 폼이 "응답 받기" 상태여야 합니다.)

## 배포

1. 이 폴더를 GitHub Pages 등 정적 호스팅에 올립니다. (파일에서 직접 열면 브라우저가 전송을 막을 수 있습니다.)
2. 학부모에게는 배포된 주소를 보냅니다. (리틀리·카톡 링크 등에 붙여 사용)
3. 첫 실제 제출 후 구글폼 "응답" 탭에서 한 건이 들어왔는지 확인합니다.
   no-cors 특성상 페이지에서는 서버 기록 여부를 알 수 없어, 전송 실패 시에만 오류 안내가 뜹니다.

## 선택: 서명 원본을 드라이브에 함께 보관

`index.html` 상단

```js
const APPS_SCRIPT_URL = '';
```

에 Apps Script 웹앱 URL을 넣으면 제출 시 서명 PNG(base64)와 제출 정보가 함께 POST 됩니다.
(스크립트는 별도 작성 필요. 비워 두면 구글폼 제출만 수행)

## 폼을 수정할 때

`ENTRY` 상수(entry ID)와 `AGREEMENTS` 배열(조항 원문)이 이 페이지의 유일한 데이터 원천입니다.
구글폼의 문항·entry ID가 바뀌면 이 두 곳만 고치면 화면·인쇄본에 함께 반영됩니다.
