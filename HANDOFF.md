# HANDOFF: 브레인스토밍 단계, cyber 0.5.18 (2027-01-01)

## 목표

tars-linux용 내장 AI 코딩 에이전트 tars-agent. 본보기는 Claude Code이고, 다른 점은 모델이 JSON 도구 호출 대신 Cyber 스크립트를 써서 실행하는 CodeAct 방식이라는 것이다. 호스트는 Zig 0.17.1, 런타임은 libcyber(soomtong/cyber) 정적 링크. 본체 코드는 아직 없다. 버릴 스파이크 코드가 spike/에 있다.

지금은 오케스트레이션(컨덕터와 워커)을 브레인스토밍한다 (ADR 0035). 아이디어와 열린 질문은 docs/ideas/orchestration.md에 있다.

## 현재 브랜치

`main`. 커밋과 push는 Claude에게 위임돼 있다 (ADR 0018). push 전에 fetch, 들어온 커밋 확인, rebase를 한다.

## 완료된 작업

- M0 스파이크 1(호스트 경계), 2(제공자), 3(x86_64 교차 빌드). tars 게스트에서의 실행은 남았다. s1 검사 61개는 0.5.18에서 모두 통과한다
- 명세 00~14, 스파이크 검토 문서, Cyber 부분집합 안내
- 의존과 안내의 기준은 릴리스 cyber 0.5.18(`91499938`)이다. 설치된 CLI는 `/opt/homebrew/bin/cyber`
- DSH 검토 (ADR 0036), 모델 구성 결정 (ADR 0037)
- 0.5.18의 CodeAct 비교 회차: 42개 중 39개 통과 (검토 문서 5절, 원자료 spike/s2/out/0.5.18/)

## 시도했으나 실패한 접근

- fx의 파일을 베끼지 않는다(Apache-2.0, ADR 0003). 재구현한다
- 회차 도중에 안내를 고치지 않는다. `s2 --guide`는 실행마다 그 파일을 읽어 회차가 섞인다 (기본 안내는 빌드 때 박힌다)
- `?ref=<태그>`만 주면 zig가 annotated 태그를 기본 브랜치 머리로 푼다. `#<커밋>`을 붙인다 (docs/deps.md)
- `zig fetch --save=cyber <url>`로 `.path` 의존을 덮으면 zon이 깨진다. `zig fetch <url>`로 해시만 받고 손으로 고친다. `.url`만 고치고 `.hash`를 두면 zig가 조용히 옛 패키지를 쓴다
- 교차 빌드는 `zig-out/bin`을 덮는다. `replay` 전에 네이티브로 다시 빌드한다. 지금 남아 있는 zig-out도 다시 빌드하고 쓴다
- `s1 replay`의 종료 코드는 컴파일 오류에도 0이다. 출력의 `validate=COMPILE`을 본다
- 안내의 오류 문구는 CLI만으로 확인하지 않는다. 세션과 결과가 다른 것이 있다. `s1 replay`로도 본다
- ReleaseFast 빌드의 충돌 기호는 믿을 수 없다. s1 사본을 Debug로 빌드한다 (scratch에서)
- trace는 .gitignore에 걸린다. `rg --no-ignore`를 쓴다
- trace에 0 바이트가 섞이면 UTF-8 로케일의 BSD grep이 한글 패턴을 0으로 센다. `LC_ALL=C grep`을 쓴다
- zsh는 맞는 것이 없는 glob에서 명령 전체를 멈춘다. macOS의 `ls -t`는 eza 별칭이라 `/bin/ls`를 쓴다

## 남은 작업

정본은 docs/TODO.md다. 본체 구현은 페어 코딩이다 (CLAUDE.md, ADR 0012).

물었고 답을 받지 않은 것:

- 되돌릴 수 없는 일의 첫 승인 분담. 추천안: 절차를 거친 push만 컨덕터(Astra와 함께), 강제 push, 태그와 릴리스, 배포, 작업 디렉터리 밖 삭제, 밖으로 데이터를 보내는 요청, 보호 규칙 대상은 사람

사용자가 정할 것:

- 나눈 안내와 통째 안내의 CodeAct 비교를 돌릴지 (제공자 비용, ADR 0033)
- `os` 대신 능력으로 넓힐 후보(fs.mkdir, fs.remove, fs.copy, fs.move, env.get)를 언제 정할지 (04, ADR 0026)
- 표준 모듈의 예제를 안내에 넣을지 (TODO C1, C2의 남은 게이트)
- 본체가 VM 충돌로 프로세스가 끝나는 경우를 어떻게 다룰지, 검증 뒤 symbol hint를 모델에게 넘길지, `print(!str)` 오류를 능력의 모양으로 줄일지 (검토 문서 9절, 본체의 능력 설계 때)
- 검토 문서를 읽고 ADR 0017의 추천을 받거나 바꾼다. 그 뒤 spike/를 지운다

## 핵심 파일

- `docs/ideas/orchestration.md` — 브레인스토밍 노트
- `docs/decisions/0035`, `0036`, `0037` — 오케스트레이션 요구, DSH 차용, 모델 구성
- `docs/references/2027-01-01-dsh-review.md`, `2026-11-20-fx-agent-review.md` — 차용 후보
- `docs/spikes/2026-11-14-m0-spikes-review.md` — 스파이크 검토
- `docs/spec/08-cyber-implementation.md` — 기준 빌드의 사실
- `spike/s1/src/main.zig` — 검사, `replay`, `spawn`. `spike/s2/src/vm.zig` — 검증, 실행, 승인, reset 알림

## 다음 에이전트에게

0. 본체 코딩은 사용자가 시작하자고 할 때 한다. 본체 단계를 시작할 때 그 단계에 걸린 차용 후보를 단계 표의 결정 칸에 함께 낸다
1. 사용자 규칙(~/.claude/CLAUDE.md):
   - 응답은 한국어로 한다
   - 문서와 주석에 ** 강조를 쓰지 않는다
   - 커밋은 접두사 없이 첫 글자 대문자, 80자 이내로 쓴다
   - 검색은 rg와 fd로 한다. 문서 코드 펜스는 ~~~다
   - 결정은 docs/decisions에 `NNNN-slug.md`로 남기고 MEMORY.md에 한 줄을 더한다
2. 본체 구현은 페어 코딩이다. 구조에 관한 결정은 사용자가 정한다. 지금은 제약을 늘리기보다 열어 두고 살펴보는 단계다
3. 문서는 지금 참인 것만 적는다 (ADR 0020). 세션 이력과 버전별 변천을 HANDOFF와 TODO에 쌓지 않는다. 그것은 git 이력에 있다
4. cyber 의존과 프롬프트 동기화는 릴리스가 나올 때만 한다 (ADR 0023). cyber, tars-linux 저장소는 읽고 빌드만 한다. 편집은 사용자가 지시할 때다 (ADR 0013)
5. 키는 환경 변수 DEEPSEEK_API_KEY, OPENROUTER_API_KEY. OPENAI_API_KEY는 OpenAI가 401로 거절한다. 모델이 쓴 명령은 jail.zig의 샌드박스 안에서만 돈다
