# 0023 cyber 의존과 프롬프트 동기화는 릴리스를 따른다

상태: 사용자 지시 (2027-01-01). "앞으로 tars-agent 프롬프트 동기화 작업은 실제로 버전이 릴리즈 되면 진행하는 것으로 하겠습니다."

## 결정

스파이크(그리고 본체가 생기면 본체)의 cyber 의존과 모델에게 주는 안내는 soomtong/cyber의 릴리스가 나올 때 맞춘다. `latest` 프리릴리스와 master는 따라가지 않는다. 지금은 릴리스 0.5.18(`91499938`)이다.

- build.zig.zon: `zig fetch --save=cyber "git+https://github.com/soomtong/cyber?ref=<태그>#<태그의 커밋>"`(커밋이 없으면 zig가 annotated 태그를 기본 브랜치 머리로 풀 수 있다).
- build.zig: `dev = false`. 버전 문자열은 `Cyber 0.5.18 build-0-local` 꼴이다.
- s1 검사 0은 버전 문자열을 비교하지 않고 `Cyber `로 시작하는지만 본다.
- 문구를 CLI로 볼 때는 설치된 `cyber`를 쓴다.

## 근거

안내는 cyber 패키지의 agent-guide.md에서 나오므로(ADR 0022, 0033) 의존을 옮기는 것이 곧 프롬프트 동기화다. 릴리스에 맞추면 설치된 CLI와 같은 빌드를 보게 된다.

## 적용

- 릴리스가 나오면 두 스파이크에서 `zig fetch --save=cyber`를 돌리고 s1, 안내의 코드 블록, 열린 요청의 재현을 돌린 뒤 문서를 고쳐 쓴다.
- 릴리스 전의 cyber 수정을 확인해야 하면(요청의 회신 등) `zig build --fork=<cyber 저장소>`로 보기만 하고 의존은 옮기지 않는다.
- 문서의 기준 줄은 커밋 대신 버전(`cyber 0.5.18`)으로 적는다.

## 버린 대안

- 가장 새 빌드(`latest`, master)를 따르기: 사용자 지시로 릴리스를 따른다.
