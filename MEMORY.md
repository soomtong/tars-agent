# MEMORY

결정 요약 색인. 상세는 docs/decisions 참고. 결정 파일은 `NNNN-slug.md`로 번호를 이어 매긴다. 사용자 지시로 정한 규칙도 같다.

- [0001 구현 언어와 실행 모델](docs/decisions/0001-implementation-language.md) — CodeAct, 실행 언어 Cyber fork
- [0002 호스트 구현 방식](docs/decisions/0002-host-implementation.md) — Zig + libcyber (방식 A)
- [0003 라이선스](docs/decisions/0003-license.md) — BSD 3-Clause
- [0004 프로세스 모델](docs/decisions/0004-process-model.md) — 세션당 프로세스 하나, 데몬은 후속
- [0005 저장소, 런타임 링크, 배포](docs/decisions/0005-repository-and-distribution.md) — 이 저장소, cyber 정적 링크, sha256 릴리스
- [0006 능력 표와 CodeAct 판정](docs/decisions/0006-capability-table-and-codeact-gate.md) — comptime 표 단일 소스, direct 대조군, 통과 기준
- [0007 권한 모델](docs/decisions/0007-permission-model.md) — 프로파일과 모드, proc.exec와 proc.sh, Landlock
- [0008 세션 기록, 재개, 컴팩션](docs/decisions/0008-session-and-history.md) — 덧붙이기만, VM은 복원하지 않음
- [0009 v1에서 뺀 것](docs/decisions/0009-v1-scope-cuts.md) — 뺀 항목과 되살리는 조건
- [0010 없는 것은 Cyber에 만든다](docs/decisions/0010-build-what-cyber-lacks.md) — 순수 계산은 cyber 표준 모듈, 세계에 닿는 것만 능력
- [0011 승인 대기는 VM 밖에서](docs/decisions/0011-approval-wait-outside-vm.md) — 능력은 Future를 돌려주고 CL_AWAIT로 루프가 승인
- [0012 초기 아키텍처는 페어 코딩](docs/decisions/0012-pair-coding-initial-architecture.md) — 결정, 편집, 기능을 나눠 공유, M0 스파이크는 함께 만들고 버림, 구조 결정은 사용자
- [0013 범위](docs/decisions/0013-scope-coding-agent-and-tars-self-operation.md) — 코딩 에이전트, tars 자기 조작(명령 실행, 콘솔 입력), tars-linux 개선 포함
- [0014 개발 중 저렴한 모델](docs/decisions/0014-cheap-models-for-development.md) — 전송 형식 둘(Anthropic Messages, OpenAI Chat Completions) 지원, 기본 제공자 DeepSeek, 평가는 OpenRouter의 Qwen, stop_reason 어긋남
- [0015 제공자 설계](docs/decisions/0015-provider-message-model-and-adapters.md) — 자체 메시지 모델(블록 기반), 형식별 어댑터, 제공자는 설정 데이터, 원문은 불투명 칸
- [0016 동시 승인과 v1의 fiber](docs/decisions/0016-concurrent-approvals-and-fibers-in-v1.md) — 요청 번호 순으로 하나씩 묻고 resume, 안내는 fiber와 scope를 가르치지 않음, 되살리는 조건
- [0017 M0 스파이크의 발견과 추천](docs/decisions/0017-m0-spike-findings.md) — cyber 0.4.13 기준: 아티팩트 링크, Future[!str] 능력, 세션 검증과 reset 알림, 승인 흐름, 상한, deny_spawn, 두 형식 확인. 본체 추천
- [0018 커밋과 push 위임](docs/decisions/0018-commit-delegation.md) — 의미 있는 변경은 묻지 않고 커밋하고 push. push 전에는 fetch, 확인, rebase, 충돌 해결
- [0019 스파이크의 결함은 모두 고치고 진행](docs/decisions/0019-fix-spike-defects-first.md) — 우회를 본체에 옮기지 않는다. 이웃 저장소 결함은 요청, 수정, 재현 통과 확인 뒤 진행
- [0020 문서는 지금의 상태만](docs/decisions/0020-docs-current-state-only.md) — 고쳐진 결함, 걷어 낸 우회, 버전별 변천은 적지 않는다(git 이력에 있다). 반영된 요청서는 지운다
- [0021 pi 하네스에서 가져온 것](docs/decisions/0021-borrow-from-pi-harness.md) — 결과 상한은 모델 쪽(능력 반환 1 MiB), steering 큐, 벽시계는 VM 안 시간만, 크래시 재개의 짝 맞추기, 컴팩션 요약의 틀, fs.edit 정규화 일치. 최근 구간 원문 유지는 열어 둠
- [0026 세계는 능력으로만, os는 열지 않는다](docs/decisions/0026-world-through-capabilities.md) — 배치의 힘은 주고 세계에 닿는 길은 능력 하나. 허용 목록 core, meta, c, math, json, toon, regex, peg, time, path, random, numeric, test(meta, c는 의존). 능력을 넓혀 메운다. 방향은 os를 호스트 콜백으로(D)
- [0027 path 허용](docs/decisions/0027-allow-path-module.md) — 0.4.14의 경로 문자열 모듈. 파일 시스템을 보지 않아 능력이 필요 없다. 의존 모듈 없음
- [0028 test 허용](docs/decisions/0028-allow-test-module.md) — 순수 Cyber 검사 함수. 정본 안내가 `use test`를 가르쳐 연다. 실패는 panic(최상위 지역이 사라진다)
- [0032 random 허용](docs/decisions/0032-allow-random-module.md) — 계산과 OS 엔트로피만 쓰는 난수 모듈. 의존은 math. 시드 없는 값은 세션 기록으로 재현되지 않는다
- [0034 numeric 허용](docs/decisions/0034-allow-numeric-module.md) — 수의 배열과 통계. 의존은 math. 네이티브 커널도 메모리 상한과 연료를 받는다. `==`는 마스크라 `a.equal(b)`로 견준다
- [0025 json, toon, regex, peg 허용](docs/decisions/0025-allow-agent-std-modules.md) — tars-agent를 위해 만든 순수 계산 모듈. 로더는 c, test만 막는다. 안내에 가르칠지는 따로
- [0024 time 모듈 허용, clock.now 없음](docs/decisions/0024-allow-time-module.md) — time은 시계와 zoneinfo를 직접 읽는다. 시각 읽기는 세션 기록에 남지 않는다. 리플레이가 필요해지면 시계 함수 바꿔 끼우기나 cyber 요청
- [0023 cyber는 릴리스를 따름](docs/decisions/0023-cyber-follows-releases.md) — 의존과 프롬프트 동기화는 릴리스가 나올 때 한다. `latest`와 master는 따라가지 않는다
- [0022 안내는 cyber agent-guide.md에 호스트 덧붙임](docs/decisions/0022-guide-from-cyber-agent-guide.md) — 언어 설명의 정본은 cyber의 docs/agent-guide.md, tars-agent는 능력, 막는 모듈, 세션 규칙만 덧붙인다. 기준 빌드 패키지에 있다. 덧붙임은 가이드를 바로잡지 않는다. 모으는 모양은 0033
- [0029 외부 프로토콜의 범위](docs/decisions/0029-protocol-scope.md) — MCP 클라이언트는 M6, MCP 서버 방향은 후속, ACP는 이벤트 타입의 대조 기준이고 어댑터는 M6 뒤, AHP는 agentd 설계 때 먼저 검토, A2A는 범위 밖
- [0030 fx에서 가져온 것](docs/decisions/0030-borrow-from-fx.md) — 세션 줄 머리(v, seq, ts, type, crc), 턴을 닫는 줄 뒤 fsync, 찢긴 꼬리 자르기, flock 잠금, 헤드리스 json 결과, Zig 0.17.1 지뢰(deps.md). 이벤트 타입의 도구 수명과 능력 표의 두 술어는 편집할 때 정함

- [0033 안내를 스킬처럼 나누기](docs/decisions/0033-guide-split-like-skill.md) — agent-guide.md의 일부만 프롬프트에 싣고 나머지 절과 모듈 API는 help(name). 효과는 아직 재지 않음
- [0031 스펙 검토의 열린 것](docs/decisions/0031-spec-review-open-items.md) — 메시지 모델과 하네스 알림, 제공자 항목, 권한 판정 순서와 규칙 문법, 읽기 범위, 설정 키와 명령행, 능력의 생략 인자, ui.ask 경로, 평가 모델과 단계 E. 사용자가 추천안을 받음
- [0036 DSH를 참고한다](docs/decisions/0036-borrow-from-dsh.md) — DeepSeek Harness 기능 차용 허용
- [0037 모델 구성](docs/decisions/0037-model-setups-and-openai-subscription.md) — OpenAI 구독이 있으면 구독(Astra), 없으면 DeepSeek에 OpenRouter의 Astra를 잠깐. 구독 없는 구성이 먼저, 구독 경로(Responses와 OAuth)는 그 뒤. 한도에 닿으면 일반 작업만 DeepSeek으로
- [0035 오케스트레이션과 브레인스토밍 우선](docs/decisions/0035-orchestration-and-brainstorm-first.md) — 컨덕터가 서브에이전트 제어, 상태 UI, 병렬 LLM 호출. 코딩 전에 아이디어와 계획을 다듬음

## 결정이 아닌 참고

- [DSH 검토](docs/references/2027-01-01-dsh-review.md) — 승인 심사 실측(DeepSeek 심사자는 약함), 차용 후보 D1~D13, DSH에 없는 것, 세션 기록 업로드 기본 켜짐
- [오케스트레이션 아이디어](docs/ideas/orchestration.md) — 명령과 이벤트 하나, 지켜보기, 워커를 담는 곳, 파일 충돌, 열린 질문

- [초기 요구사항 대조](docs/spec/09-legacy-requirements.md) — 이력, 재검토에서 바꾼 것과 닫은 질문
- [code mode와 cyber 설계 검토](docs/references/2026-11-15-code-mode-and-cyber-design.md) — 다른 하네스의 code mode 구현(Claude Code 공식 문서, pi 확인, 나머지 전언)과 CodeAct 비교, cyber PR #7 중 우리에게 닿는 것(표준 오류 어휘가 첫째)
- [fx 검토](docs/references/2026-11-20-fx-agent-review.md) — vercel-labs/fx(Zig 0.17.1, JSON 도구 호출, 모델 검토자 auto)에서 참고할 곳, 배울 방법, 차용 후보 A1~A13과 B1~B7. 받은 것은 ADR 0030
- [M0 스파이크 검토 결과](docs/spikes/2026-11-14-m0-spikes-review.md) — cyber 0.4.13(비교 회차는 0.4.12): 에이전트가 도는 법, 스파이크별 실측, direct 대 CodeAct, 모델이 틀리는 곳, 안내, 아키텍처 추천
