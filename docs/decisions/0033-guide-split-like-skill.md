# 0033 Cyber 안내를 스킬처럼 나누고 나머지는 help로 읽게 한다

상태: 사용자 결정 (2026-12-25). cyber의 스킬(`cyber doc --skill`)을 "제품의 안내로" 쓴다. ADR 0022의 "언제, 어떤 모양으로 모을지"를 닫는다.

## 결정

모델에게 주는 Cyber 안내의 정본은 그대로 cyber 패키지의 `docs/agent-guide.md`다(ADR 0022). 통째로 싣지 않고 cyber의 스킬과 같은 자리에서 나눈다.

- 시스템 프롬프트에 싣는 것: 안내의 머리말, "Principles", "Write this, not that", help 주제의 표. 그 앞에 호스트 덧붙임(`prompt/cyber-host.en.md`)을 둔다.
- 필요할 때 읽는 것: 나머지 절. 스크립트가 `print(help('methods'))`로 읽는다. 주제는 python, methods, modules, ownership, errors, examples이고 묶음은 cyber `src/doc_cli.zig`의 `skill_refs`와 같다.
- 모듈 API: `help('json')`처럼 모듈 이름을 주면 패키지의 `docs/api.json`에서 시그니처와 설명의 첫 문장을 준다. `cyber doc --api`의 자리다.
- 싣지 않는 것: "Running and checking code"(`cyber` 명령을 쓰는 법이다). "Modules"에서는 세션이 싣는 모듈의 항목만 준다.
- 레시피(`docs/agent-recipes.md`)는 주지 않는다. `os` · `http`를 쓰는 프로그램이라 세션에서 돌지 않는다.
- 안내에 절이 더해지거나 이름이 바뀌면 시험과 실행이 그 제목을 말하고 실패한다.

## 근거

- 스파이크 s2의 시스템 프롬프트가 8,028바이트다. `--guide`로 `prompt/cyber-subset.en.md`를 통째로 실으면 약 29,000바이트로 4,000토큰 목표를 넘는다.
- 언어 설명을 손으로 맞추는 사본이 없어진다. 기준 빌드를 올리면 안내도 함께 올라간다.
- 스킬 파일을 그대로 싣지 않는 것은, SKILL.md가 `cyber` 명령의 설치와 `references/` 파일 읽기를 전제하기 때문이다. 세션에는 둘 다 없다. 스킬이 만들어지는 원본(`agent-guide.md`)은 패키지에 있어 CLI 없이 같은 나눔을 만든다.

## 비용과 모르는 것

- 모델이 읽어야 할 때 help를 부르지 않고 추측할 수 있다. 부르면 스텝이 는다. 나눈 안내로 돌린 회차는 있지만(검토 문서 5절) 통째 안내(`s2 --guide ../../prompt/cyber-subset.en.md`)와 같은 빌드에서 견준 적은 없다. 견줄지는 제공자 비용이 들어 사용자가 정한다.
- 출력 상한이 안내를 자르지 않게, s2는 그 run에서 help가 돌려준 만큼 상한을 늘린다(16 KiB까지). 본체의 상한 규칙(03)에 이 예외를 둘지는 능력 설계 때 정한다.

## 적용

- spike/s2: `src/guide.zig`(나누기와 help), `zig build test`(절의 자리와 주제 검사), `--print-system`, `--scripts`(둘 다 제공자를 부르지 않는다).
- `prompt/cyber-subset*.md`는 비교의 기준으로 남긴다. 비교가 끝나면 지울지 정한다.
- 사용자 스킬(SKILL.md 디렉터리)은 M6 그대로다(ADR 0009). 이 결정은 Cyber 안내에만 닿는다.

## 버린 대안

- 안내를 통째로 싣기: 목표를 넘고 호스트에 없는 것(`os`, `http`, `cyber` 명령)을 함께 가르친다.
- 저장소의 `.claude/skills/`에 스킬을 설치: 이 저장소에서 일하는 에이전트에게만 닿고 제품은 바뀌지 않는다.
