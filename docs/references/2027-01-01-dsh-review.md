# DeepSeek Harness(DSH) 검토

대상: deepseek-ai/deepseek-harness `c66d0951`(2026-12-29), deepseek-ai/dsh-superagent-prototype `8c32a9d`. 둘 다 MIT. superagent는 DeepSeek이 공식 제품이 아닌 연구용 프로토타입이라고 적는다.

방법: 받아서 읽기만 했고 실행하지 않았다. superagent는 문서와 프롬프트를 읽었다. 본체는 조사 에이전트가 읽었고 상당수는 README와 docs의 서술이다. "직접 확인"이라고 적은 것만 원문을 다시 읽었다. 경로는 packages/ 기준이다.

## 구조 차이

DSH는 TypeScript 플러그인 구조(Cordis)이고 우리는 libcyber를 잇는 Zig 호스트다. 가져오는 것은 설계와 문구이고 코드가 아니다. 문구를 옮기면 저작권 표시를 남긴다.

DSH에도 모델이 프로그램을 쓰는 방식(PTC)이 있다. `run_code`가 TypeScript를 받아 도구를 SDK로 부르고, `inspect()`한 값만 대화에 들어간다. `Promise.all`로 겹친 호출 가운데 안전한 것은 함께 돌고 바꾸는 호출은 혼자 차례로 돈다 (core/tool-registry-ptc/README.md, 직접 확인).

## 승인 심사의 실측 (직접 확인)

experimental/auto-review는 응답의 호출 전부를 실행 전에 모델 하나가 한 번에 심사한다. 근거는 .agents/notes/implemented/feature/2026-11-10-auto-review-response-review.md다.

- DeepSeek 모델은 느슨하게 판정해 따로 엄한 규칙을 쓴다. 잴 때의 모델은 하나다.
- 단계 326개를 4번씩 심사: 실제 단계 가운데 거부해야 할 것을 막은 비율이 표준 규칙 16.4%, 엄한 규칙 37.9%다. 만든 단계는 84.7%에서 98.9%다.
- 어느 쪽이든 괜찮은 단계를 막은 비율은 2.7%에서 30.0%로 올랐다.
- 문구를 정할 때 통과한 단계를 알고 있었다(in-sample).
- 도구 결과를 심사 입력에서 빼면 정확도는 조금 내리고(91.1→89.4, 94.4→93.0, 85.0→84.5) 비용과 주입 통로가 준다.

읽는 법: DeepSeek 심사자 하나로는 실제로 막아야 할 것의 절반 넘게가 지나갔다. 승인의 무게는 샌드박스와 규칙에 두어야 한다 (ADR 0007, 0030과 같은 방향).

판정 방식: 위험(low, medium, high)과 사용자 승인 범위(direct, indirect, forbidden, none)를 따로 적는다. 하나라도 거부면 전부 실행하지 않는다. 거부가 3번 이어지면 사용자에게 묻거나 멈추거나 더 안전한 길을 찾게 한다. 심사 자체가 실패하면 사용자에게 묻고, 물을 곳이 없으면 거부한다.

## 차용 후보

| # | 내용 | 출처 | 닿는 곳 |
|---|---|---|---|
| D1 | 재개할 때 "시작하지 않음"과 "결과를 모름"을 가른다. 결과를 모르는 것은 다시 해도 되는 것만 다시 한다 | core/session/src/repair.ts | 07, 회복력 |
| D2 | 질문에 기한을 두고, 지나면 독립된 일을 계속하며 질문은 열어 둔다. 시간 초과는 승인이 아니다 | interaction/tool-ask-user/README.md | ui.ask, 착수 |
| D3 | 호출마다 겹쳐도 되는지를 두고, 읽기는 함께 바꾸는 것은 차례로 | core/tools/src/batch.ts | 능력 표(ADR 0030의 술어), 병렬 |
| D4 | 서브에이전트 완료는 알림으로. 폴링하지 말고 차례를 끝내라고 지시 | subagent/tool-subagent/src/index.ts | 갈림길 1 |
| D5 | 동시 서브에이전트 상한을 넘으면 줄 세우지 않고 거절(교착 방지), 깊이 기본 1 | subagent/subagent/README.md | 열린 질문 4 |
| D6 | 같은 호출 3, 5, 8회에 알림 | guard/repeat-tool-reminder | 02의 반복 경고와 대조 |
| D7 | 세션 기록을 되돌려 API 키 없이 루프를 시험 | test-support/llm-replay | 13, 14 |
| D8 | 시스템 프롬프트를 고치지 않고 바뀐 것은 히스토리 뒤에 붙인다(캐시) | llm/llm-deepseek | 02, 10 |
| D9 | 메인 에이전트는 배분만. 코드와 로그를 보지 않고, 원 요청에 계획이나 완료 기준을 덧붙이지 않는다 | superagent prompts/orchestrator.md, shared.md | 컨덕터, 과제서, 열린 질문 3 |
| D10 | 스스로 일을 잡는 기능은 처음에 "받았을 것"만 기록(observe)하고 나중에 켠다 | superagent docs/002 | 컨덕터 승인, 열린 질문 1 |
| D11 | 할 일을 먼저 저장하고 실행. 재시작한 워커에게 바깥 행동을 되풀이하기 전에 git과 GitHub를 확인하라고 알린다 | superagent docs/003 | 회복력 |
| D12 | 패널은 사람이 필요한 것을 먼저 보이고 정상 상태는 자리를 쓰지 않는다 | superagent docs/000 | 상태 UI |
| D13 | 사람 앞의 질문은 한 번에 하나, 구체적으로 | superagent docs/000 | 착수 |

## 우리에게 이미 있는 것

- 넘친 결과를 앞뒤와 파일 경로로 남기기 (03, ADR 0021)
- DeepSeek의 Anthropic 형식을 기본으로 두고 thinking을 되돌리기 (10). DSH는 DeepSeek에 이 형식만 쓴다.

## DSH에 없어 우리가 만들어야 하는 것

- 부모가 자식의 승인 요청에 답하는 길. 자식은 approval `never`로 고정이다 (subagent/subagent/src/child-agent.ts).
- 타입 있는 보고. 완료 알림은 마지막 글만 담는다.
- 자식마다의 시간, 토큰 예산. turn의 스텝 상한도 찾지 못했다.
- 일하기 전의 질문을 강제하는 문. plan 모드는 안내에 가깝다.
- 병렬로 쓰는 자식의 작업 트리 격리. worktree는 실험 기능이고 자기 세션이 옮겨 가는 것이다.

## 주의

DSH를 직접 돌려 본다면: 공식 DeepSeek API를 쓸 때 세션 기록 업로드(`dsh_session_log`)가 기본으로 켜져 있다. 설정의 Data management 스위치나 `enabled: false`로 끈다 (session/session-log-deepseek, 직접 확인).
