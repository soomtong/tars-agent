# 요청: 세션에서 `fn main()`을 돌린 뒤 `main` 없는 입력이 모두 거절된다 (cyber 948b3d9e)

상태: 열림 (2026-12-27, 2026-12-30에 `60292ebf`에서도 같은 것을 확인). 결함이다. 세션이 `main`에 갇히므로 tars-agent는 본체 첫 단계 전에 닫는다(ADR 0019).

## 배경

CodeAct 비교 회차(검토 문서 5.6)에서 qwen3.8-flash의 과제 둘이 이 오류를 모두 7번 받았다. 안내가 `fn main():`만 둔 스크립트가 호출 없이 돈다고 가르치므로 모델이 스스로 이 꼴에 들어선다. 문구가 고칠 길을 말하지 않아 한 과제는 스텝 15개(상한)를 다 썼다.

`90807512` 의존으로 빌드한 s1에서도 같다. `948b3d9e`에서 생긴 회귀가 아니다. 그보다 앞의 빌드는 보지 않았다.

## 재현

한 VM, `persist_main`(`s1 replay <파일>`, 스크립트는 `=====` 줄로 나눈다).

~~~cy
fn main():
    print('in main')
=====
print('after main')
=====
fn main():
    pass
=====
print('again')
~~~

~~~
script 0: validate=SUCCESS eval=SUCCESS 출력=in main
script 1: validate=COMPILE | CompileError: Expected `main` to be a function.
script 2: validate=SUCCESS eval=SUCCESS 출력=
script 3: validate=COMPILE | CompileError: Expected `main` to be a function.
~~~

- 검증 없이 eval만 해도(`nv`) 같다.
- `main`이 든 스크립트가 컴파일에 실패하면 갇히지 않는다. 성공한 뒤에만 난다.
- `persist_main`이 아닌 VM은 cyber의 `examples/libcyber/host_tool.c`가 'body after main'으로 이미 본다.

## 짐작

`src/compiler.zig`의 `compileInner`가 `main_chunk`에서 `main`을 찾아 `main_func.type != .func`이면 이 오류를 낸다. 앞 입력에서 이어받은 이름은 함수 심볼이 아니라 별칭이라 여기에 걸리는 것으로 보인다. 확인하지는 않았다.

## 바라는 것

- 앞 입력의 `main`은 이번 입력의 프로그램 진입점으로 보지 않는다. `main`이 없는 입력은 최상위 문장으로 돈다.
- 새 입력이 `main`을 선언하면 전처럼 그것을 부른다.

고쳐지면 s1에 이 순서를 검사로 넣는다.
