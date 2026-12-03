# 0032 random 모듈을 연다

상태: 사용자 결정 (2026-12-02). "세션 허용 목록에 `random`을 열어주기."

## 결정

cyber 0.5.1에 새로 생긴 표준 모듈 `random`을 스크립트에 연다. 허용 목록은 core, meta, c, math, json, toon, regex, peg, time, path, random, test와 호스트 능력 모듈이다(ADR 0026).

## 근거

- 모듈 함수(`int(1..=6)`, `float`, `uniform`, `chance`, `normal`, `choice`, `shuffle`, `seed`)와 따로 드는 생성기 `Rng(n)`은 계산이다. 스레드마다 생성기 하나를 두고 처음 쓸 때 시스템에서 시드를 받는다.
- 보안 함수(`secure_bytes`, `secure_int`, `token_hex`)는 매번 시스템 보안 난수원을 부른다(syscall). 엔트로피를 읽을 뿐 파일 · 네트워크 · 프로세스에 닿지 않으므로 능력 층을 거칠 이유가 없다. 난수원이 없으면 panic이다.
- 의존 모듈은 이미 허용된 `math` 하나다(`use math`).
- 막아 두면 학습 데이터의 `import random`을 떠올린 모델이 `Failed to load module: random`으로 스텝을 버린다. cyber는 `math.random()`을 지웠으므로 다른 길도 없다.

## 비용

- 시드를 주지 않은 값은 세션 기록으로 재현되지 않는다. 시계를 읽는 `time`과 같은 성질이다(ADR 0024). 재현이 필요한 스크립트는 `random.seed(n)`이나 `random.Rng(n)`을 쓴다. 같은 시드는 모든 cyber 버전에서 같은 수열이다(cyber 매뉴얼의 약속).

## 적용

- spike/s1, s2의 호스트 로더 허용 목록과 s1의 모듈 API 거름에 `random`을 넣었다. 안내 두 판의 "싣는 모듈" 줄(150행)과 스펙 03, 04, 05, 06, 08, 12를 고쳤다.
- 두 스파이크의 의존을 cyber 0.5.7로 올리고(2026-12-03, ADR 0023) s1에 검사 7a5를 더했다: `use random`이 실리고, `random.seed(42)` 뒤 `random.int(1..=6)`이 `random.Rng(42).int(1..=6)`과 같고, `random.token_hex(8)`이 16글자다.
