# Cyber 런타임 사실과 제약

출처: soomtong/cyber의 src/include/cyber.h, docs/docs.md, docs/decisions (project_tars_agent_runtime_review, project_embedding_agent_loop, project_vm_interrupt, project_stack_limit, project_memory_limit, project_compile_alloc_failure, project_spawn_nested_await, project_compiler_limits, project_coroutines, project_sigils, project_compile_error_report, project_fmt, project_sort_closures, project_error_sets). 기준은 soomtong/cyber 0.4.15 (ADR 0023, docs/deps.md), 확인일 2026-11-18. 구현을 시작하기 전에 다시 확인한다.

## 확인된 사실

- fork 용도: 스크립트 CLI와 tars 에이전트 루프의 실행 언어. 백엔드는 바이트코드 VM이고 JIT, LLVM 백엔드는 없다. minimum_zig_version은 0.17.1이다.
- 언어: 정적 타입과 값 소유권(move, &T 빌림, ^T ARC). 에러는 !T와 error.Name 값이고, 이름의 닫힌 집합을 적은 E!T도 있다(아래 error set). 보간은 %{}. 코루틴은 둘이다. generator fn(stackless, 값을 낸다)과 fiber/suspend(stackful, 기다린다). 그 밖에 spawn Thread + Future가 있다. symbol 리터럴은 symbol.name이다. 모델에게 가르치는 부분집합은 prompt/cyber-subset*.md.
- 임베딩 수치 (macOS arm64, ReleaseFast, FFI 끔, M0 스파이크 1): libcyber.a 3.06 MB(3,058,056바이트), 공개 `cl_` 함수 142개(x86_64-linux-gnu는 3.62 MB, 3,620,340바이트), VM 생성과 첫 eval 개당 2~3 ms, VM 하나가 쥔 메모리 약 2.6 MiB, 같은 VM의 validate와 eval은 200회에 각 1~2 ms.
- 상태 유지: persist_main으로 함수, 타입, use, main 지역 변수가 eval 사이에 이어진다. 같은 이름을 다시 선언하면 새 선언이 이긴다. panic과 interrupt에서는 지역 변수가 버려진다. 빌림 타입 지역은 맨 위에서 선언할 수 없다(0.5.16의 문구는 `A top level variable of the REPL cannot keep a borrow ...`, 전에는 `Cannot persist local ... of borrow type`).
- 검증: cl_vm_validate는 세션을 지우지 않고 현재 세션 위에서 컴파일만 한다. 검증한 소스의 선언은 다음 eval로 넘어가지 않는다. 설정 인자가 없고 마지막 eval의 설정(persist_main, deny_raw_ptrs, deny_spawn)을 쓴다(cyber.h에 적혀 있다). 첫 eval 전에는 모두 꺼져 있으므로 머리말을 eval한 뒤에 검증한다.
- 실패한 컴파일 뒤: 같은 VM의 다음 검증, 컴파일, eval이 그대로 되고 세션이 남는다(문자열 이스케이프 오류 포함). 실패한 컴파일이 펼친 템플릿 인스턴스는 다음 컴파일이 다시 검사하고, 실패한 컴파일이 처음 불러온 모듈은 다음 use에서 다시 불러온다. VM의 첫 컴파일이 실패하거나 컴파일러, 지역 이월 중에 할당이 실패하면 다음 eval이나 검증이 reset된 VM에서 시작한다. cl_vm_reset_pending(vm)이 그것을 알려 준다. panic과 interrupt는 reset이 아니다: 최상위 지역은 모두 사라지고 함수와 use는 남으며 cl_vm_reset_pending은 false다. 성공 뒤 실패한 eval의 선언은 넘어가지 않는다.
- 구조화된 컴파일 오류: cl_vm_compile_error(vm, &err)가 마지막 eval, compile, validate의 오류를 CLCompileError로 준다. kind(토큰, 파싱, 컴파일), msg(위치 없는 메시지), uri, has_loc, line, col(0부터, 바이트), len. 기본으로 컴파일러는 첫 오류에서 멈춘다. 문맥(이전 선언, 템플릿 호출 지점)은 요약 문자열(cl_vm_compile_error_summary)에만 있다. 요약에는 기본으로 터미널 이스케이프 코드가 없다(cl_vm_set_error_color로 켠다).
- 오류 모아 받기: cl_vm_set_error_recovery(vm, true)면 컴파일러가 본문(main 블록, 함수, 메서드)마다 첫 오류를 내고 나머지 본문을 계속 검사한다. 선언의 오류는 컴파일을 끝낸다. 구문 오류는 전부 낸다. 구문 오류가 있으면 본문 검사는 하지 않는다. cl_vm_compile_report_count, cl_vm_compile_report(vm, idx, &rep)가 오류 전부를 CLReport(시작과 끝의 줄, 열, 바이트 오프셋)로 준다. 세션 VM의 검증에서 확인했다(s1 검사 6n): 끄면 하나, 켜면 구문 오류 셋이 셋으로, 본문 셋의 오류가 셋으로(main의 것이 먼저) 오고, 선언 오류가 섞이면 하나이며, 실패한 검증 뒤 세션이 남는다.
- 오류 문구: 흔한 실수(Python식 문법과 `elif`, 없는 메서드 이름, 같은 이름 메서드가 있는 필드 자리, 풀지 않은 `!T`, 참조의 연산자, `?else`의 우선순위, 타입 없는 목록 리터럴의 섞인 원소, `and`로 묶은 옵션 풀기, 보간 안의 보간과 백슬래시, 끝에 닿는 `!else`/`?else` 블록)에는 고치는 법이 붙는다. 예: ``Can not find the symbol `startsWith` in `str`. Did you mean `starts_with`?``. 안내 문서는 고치는 법이 붙지 않는 오류만 따로 적는다.
- 포매터: cl_vm_format(vm, src, &out)은 cyber fmt와 같은 공백 정리를 한다. 파서만 돌고 VM 상태를 바꾸지 않는다. 결과는 OK, SYNTAX_ERROR(out은 line:col: message), INTERNAL_ERROR, NO_MEMORY.
- 상한: cl_vm_set_fuel(검사점(checkpoint)은 역방향 점프와 호출), cl_vm_interrupt(다른 스레드에서 호출 가능), cl_vm_set_stack_limit, cl_vm_set_memory_limit, cl_vm_memory_used. 상한에 걸리면 CL_ERROR_INTERRUPT 또는 panic(Stack overflow, OutOfMemory)이고 VM은 계속 쓸 수 있다. 메모리 상한은 VM이 쥔 전체 바이트 기준이라 스크립트에 N 바이트를 주려면 cl_vm_memory_used(vm) + N으로 건다. persist_main 세션에서는 eval마다 사용량이 쌓인다(0.5.10에서 한 줄 eval마다 약 10.7 KiB, 1,000회에 약 10.6 MiB. cyber docs/study/10-findings-register.md S-7). 상한을 세션 처음에 한 번만 걸면 긴 세션이 스크립트와 무관하게 상한에 닿으므로, 턴마다 그 시점의 cl_vm_memory_used(vm) + N으로 다시 건다. spawn 스레드도 같은 상한을 쓴다. cl_vm_interrupt는 스크립트가 std `net`의 소켓을 기다리는 곳(accept · read · write · recv_from 등, spawn 스레드 포함)을 약 100 ms 안에 끊는다(0.5.10 뒤 master). 이름 찾기(`net.resolve`)와 사용자 FFI 호출 안은 끊지 못한다.
- 할당 실패: eval 중 호스트 할당자가 실패해도 프로세스는 죽지 않는다. 컴파일 중이면 CL_ERROR_COMPILE이고 다음 eval 앞에서 VM을 reset한다(persist_main의 지역 변수와 선언은 사라지고 연료(fuel), 상한, 프린터 같은 호스트 설정은 남는다). 실행 중이면 panic: OutOfMemory다. VM을 만드는 함수(cl_vm_init, cl_vm_initx, cl_vm_init_mem)는 할당에 실패하면 NULL을 돌려주므로 호스트가 확인한다. 호스트 함수 안에서 값을 만드는 함수(cl_str_init, cl_slice_init 등)는 실패하면 빈 값을 돌려주고, 호스트 함수가 돌아오면 VM이 그 호출을 panic: OutOfMemory로 끝낸다. 실패한 값은 쓰지 않고 바로 돌아온다. cl_vm_alloc은 NULL, cl_symbol과 cl_error는 -1이다. cl_vm_init_mem(CLMemFuncs)으로 VM의 모든 메모리를 호스트의 alloc/free로 돌릴 수 있다. 컴파일러의 고정 한계(지역 256, 매개변수 255, 필드 255)는 CompileError다.
- 능력 바인딩: #[bind] 선언과 cl_mod_add_func. 호스트 함수는 `fn (t: *CLThread) callconv(.c) CLRet` 하나의 모양이고, 매개변수는 커서처럼 선언 순서대로 읽는다(cl_thread_str, cl_thread_int). 반환 슬롯(cl_thread_ret)은 매개변수 앞이나 뒤에 받는다. 직접 호출, 함수 포인터 값, 함수 union 값, 표준 메서드가 부르는 경로 모두 같다(검사 6m. trait 호출은 cyber의 lib 테스트가 본다). str 매개변수는 호출한 쪽이 빌려 주고 호출 뒤에 놓는다. 호스트는 cl_str_deinit을 부르지 않고(부르면 double free), 함수가 돌아온 뒤에도 쓸 문자열은 복사한다(검사 6m2). 그 밖의 값 매개변수([]T, 관리 필드를 가진 구조체)는 호스트가 소유하고 해제한다([]T는 cl_slice_deinit). [&]T로 선언하면 빌리기만 한다. `#[bind]` 함수에 기본값 매개변수는 쓸 수 없다(Cyber에 기본값 매개변수가 없다).
- 출력은 cl_vm_set_printer로 가로챈다. print, eprint 콜백의 첫 인자는 CLThread*다(VM은 cl_thread_vm(t)). 결과 값은 CLEvalResult.res, res_t와 cl_value_desc. persist_main에서는 마지막 맨 표현식이 결과다. fn main() -> T의 결과는 VM이 소유하고 다음 eval, cl_vm_reset, cl_vm_deinit까지 유효하다. cl_vm_release_result(vm)가 바로 해제한다. cl_thread_rc로 누수를 세는 호스트(평가 도구)는 먼저 이것을 부른다.
- 로더: 라이브러리의 기본 로더(cl_default_loader)는 표준 모듈 스물여섯을 안다. core, meta, math, cy, c, io, test, time, json, peg, regex, toon, path, random, retry, encoding, hash, url, term, glob, csv, binary, cbor, numeric, compress, toml이다(cyber src/compiler.zig의 `mods` 표, 2026-12-30 `60292ebf` 소스에서 확인. random은 0.5.1부터, retry는 0.5.10부터, cbor와 numeric은 0.5.17 뒤, 나머지 아홉은 0.5.11부터). os, libc, cli는 CLI 전용이다. cl_vm_set_loader로 호스트 로더를 끼워 허용 목록 밖의 이름을 거부하고 나머지를 cl_default_loader에 넘긴다(아래 "M0에서 확인한 것", ADR 0026). 점 표기(`use fs`, `fs.read`)는 호스트 로더가 그 이름에 모듈 소스를 돌려주는 것으로 된다.
- builtin 모듈(기본 로더의 열세 모듈. 각 bind가 markBuiltinModule을 부른다)의 intrinsic(@memcpy, @bitCast, @retain 등)과 #[unsafe], #[consteval], #[reserve] 속성은 스크립트에서 쓸 수 없다. 런타임 내부를 드러내는 길이 컴파일 단계에서 닫혀 있다. 호스트 모듈과 os, libc, cli는 스크립트와 같은 규칙을 받는다. @로 시작하는 함수 이름은 정해진 hook만 선언할 수 있다.
- fiber: 자기 스택을 가진 stackful 코루틴이고 같은 스레드의 힙을 공유한다. 전환은 VM 명령이라 C 스택이 끼지 않는다. 호스트 함수를 건너 suspend하면 panic(Cannot suspend across a host call.)이고, 루트 맥락의 suspend는 no-op이다. fiber로는 능력 함수 안에서 스크립트를 멈췄다 재개할 수 없다. 아래 CL_AWAIT가 그 수단이다.
- error set (cyber master 0.5.4 뒤, 2026-11-30, cyber `docs/releases/unreleased.md`의 "`error` set 타입" · "표준 모듈의 error set"): `type E error:`(`case Name` 줄)로 오류 이름의 집합을 선언하고 결과에 `E!T`로 붙인다. 합은 `A || B`이고 결과 타입에서는 괄호로 쓴다(`(A || B)!T`). 집합은 컴파일러만 보는 정보라 `E!T`의 레이아웃과 런타임 값은 `!T`와 같다(템플릿은 `Result[T, E]`, `!T`는 `Result[T, error]`). 그래서 `!T`나 `Future[!T]`를 돌려주는 `#[bind]` 함수, cl_future_complete_error, cl_error는 그대로 동작한다.
  - 호스트 선언도 집합을 적을 수 있다(`#[bind] fn f() -> Error!int`). 컴파일러는 그것을 믿고 호스트가 돌려주는 이름을 확인하지 않는다. 집합에 없는 이름(승인 거부의 `Denied` 등)으로 완료하면 스크립트의 `else` 없는 `switch err`가 아무 case도 타지 않으므로, 호스트가 낼 수 있는 이름을 모두 집합에 넣는다. 집합을 적은 Future 타입을 cl_find_type이 어떤 이름으로 찾는지는 확인하지 않았다.
  - 변환은 좁은 쪽에서 넓은 쪽으로만 암시된다: `E1!T` → `E2!T`(E1 ⊆ E2), `E!T` → `!T`. `!T` → `E!T`는 컴파일 오류라 열린 `Future[!str]`을 await해 돌려주는 래퍼는 `fs.Error!str` 같은 닫힌 결과를 돌려줄 수 없다(CLI로 확인). 닫으려면 바인딩과 래퍼를 같은 집합으로 선언한다.
  - `E!T` 함수 안의 `f()!`는 `f`의 집합이 E에 들어야 하고, 열린 `!U`를 돌려주는 `f`면 오류다. 열린 `!T` 함수 안의 `!`는 전과 같다. 그래서 모델이 쓴 함수가 닫힌 집합을 적으면 열린 능력 결과(`fs.read(p)!`)를 `!`로 넘길 수 없다. 안내는 스크립트 함수에 열린 `!T`를 쓰게 한다.
  - `err == error.X`와 `switch err`의 case는 X가 `err`의 집합에 있어야 한다(없으면 집합의 이름을 대는 컴파일 오류). 모든 이름을 다룬 `switch`는 `else`가 필요 없다. 열린 `error`는 어떤 이름과도 비교된다.
  - 함수 타입과 trait 메서드는 집합까지 같아야 맞는다. `fn(str) -> !str` 자리에 `fs.Error!str` 함수를 넘길 수 없다. 식 람다(`|s| int.parse(s)`)는 열린 `!U`를 추론한다.
  - 표준 모듈의 공개 함수는 닫힌 집합을 돌려준다. core: `int.parse` → `ParseIntError`(`InvalidCharacter`, `Overflow`), `float.parse` → `ParseFloatError`, `str.from_utf8` → `Utf8Error`. json(`json.ParseError`: `Syntax`, `Unicode`, `json.ConvertError`, `json.Error`), toon, regex(`regex.Error`: `Syntax`, `TooBig`), peg, time의 `<모듈>.<영역>Error`. os는 고정 어휘 21개의 `os.Error`다: `NotFound`, `PermissionDenied`, `AlreadyExists`, `NotADirectory`, `IsADirectory`, `DirectoryNotEmpty`, `NoSpace`, `ReadOnly`, `NameTooLong`, `TooManyOpenFiles`, `Busy`, `CrossesDevices`, `Interrupted`, `WouldBlock`, `TimedOut`, `BrokenPipe`, `ConnectionRefused`, `OutOfMemory`, `InvalidArgument`, `Unsupported`, `Unknown`. 명령은 `os.CmdError`(`os.Error`와 `TooBig`)와 `os.RunError`(더해 `ExitStatus`)다. 옛 이름 `error.FileNotFound` · `error.Closed`와 비교하던 코드는 컴파일 오류이고 `error.NotFound`를 권한다. 세션은 os를 싣지 않지만, 능력의 오류 이름을 이 어휘에 맞추면 모델이 표준 모듈과 능력에서 같은 이름을 본다(TODO).
  - 스파이크의 호스트 모듈 소스(s1, s2의 `fs_src` · `proc_src`)는 바인딩과 래퍼가 모두 열린 `Future[!str]` · `!str` · `!void`라 바뀌는 것이 없다. 같은 꼴을 FutureResolver로 흉내 낸 스크립트를 CLI로 컴파일해 확인했다(열린 래퍼의 `err == error.Denied`, 닫힌 Future를 닫힌 래퍼가 돌려주는 꼴과 `else` 없는 `switch`).
- 언어의 평가 규칙: 피연산자는 왼쪽에서 오른쪽으로 평가한다(인덱스 대입 a[f()] = g()와 레코드의 키, 값 사이는 예외). a.await() + b.await()에서 두 번째 요청은 첫 await 뒤에 나간다. fn main() -> !T가 돌려준 오류는 panic이고 호스트는 CL_ERROR_PANIC을 받는다.
- CL_AWAIT: main 스레드의 Future.await()가 미완료 호스트 Future를 만나면 eval이 CL_AWAIT로 돌아온다. 스택, 지역 변수, persist_main 상태, 남은 연료, 현재 fiber가 그대로 남는다. 호출 깊이와 generator 본문에 제약이 없다. API:
  - cl_future_new(t, future_t, tag): 호스트 함수가 돌려줄 미완료 Future[T]. tag는 호스트의 요청 번호이고 cl_future_tag(f)로 다시 읽는다. 호스트가 만들지 않은 Future(spawn, 스크립트의 FutureResolver)의 태그는 0이라 요청 번호는 1부터 쓴다. future_t는 cl_find_type(vm, "Future[!str]")로 얻는다. 호스트 함수 선언이 그 타입을 이름 지은 뒤에만 찾히고 cl_vm_reset 뒤에는 무효라 호출마다 찾는다. 반환 슬롯은 CLValue(8바이트)이고 (CLValue)(uintptr_t)f로 쓴다.
  - cl_future_complete(vm, f, &value): 값으로 완료. value는 T를 가리킨다(int는 8바이트, str은 CLstr, []T는 CLSlice). Future[!U]면 U를 넘기고 void면 NULL. 값은 복사되고 Future가 소유하므로 호스트가 놓지 않는다. 문자열 결과는 `CLstr s = cl_str_init(main_thread, bytes)` 뒤 `cl_future_complete(vm, f, &s)`. cl_future_complete_error(vm, f, cl_error(vm, "Denied")): 오류 값으로 완료(Future[!U]만).
  - cl_vm_pending_future(vm): 기다리는 Future(빌린 포인터). cl_vm_pending_futures(vm, out, cap): 기다리는 Future 목록과 개수. 보통의 await는 1개, 스크립트의 Future.wait_any(futures [&]Future[T]) -> int로 멈췄으면 목록 전체, Fiber.wait_ready()나 scope 블록의 합류로 멈췄으면 멈춘 fiber들이 기다리는 Future 전부다(순서 없음, 태그로 식별). 호스트는 아무것이나, 여러 개를 완료시키고 resume한다. cl_vm_resume(vm, &res): 이어 실행, 결과는 cl_vm_evalx와 같은 규칙. 완료하지 않고 resume하면 다시 CL_AWAIT.
  - cl_vm_abandon(vm): 멈춘 eval을 버린다. 결과는 interrupt와 같다(지역 변수는 사라지고 선언은 남는다). cl_vm_reset, cl_vm_deinit도 먼저 버린다.
  - 멈춘 동안의 cl_vm_eval*, cl_vm_validate, cl_vm_compile*은 CL_ERROR_SUSPENDED.
  - 규칙: 모든 호출과 완료는 eval을 돌리는 스레드에서 한다. 연료는 다시 채워지지 않는다(한 eval 전체를 센다). 멈춘 동안 들어온 interrupt 요청은 resume이 지운다. 그래서 승인 대기 중에 벽시계(wall-clock) 타이머가 울려도 스크립트를 끊지 않는다. 타이머는 resume 직전에 다시 시작하고, 멈춘 eval을 끊는 길은 cl_vm_abandon 하나다. cl_vm_interrupt 말고는 다른 스레드에서 부를 수 있는 함수가 없다. spawn 스레드 안의 await와 호스트 함수가 부른 스크립트 안의 await는 panic이다.
  - 스크립트가 직접 만든 미완료 Future(FutureResolver)도 CL_AWAIT가 된다. pending future에 우리 태그가 하나도 없으면 cl_vm_next_timer(vm)(다음 timer까지 나노초, 없으면 -1)를 본다. 0 이상이면 자는 fiber가 그 Future를 완료시킬 수 있으니 cl_vm_wait(vm, ns)로 기다렸다 resume하고, -1이면 abandon한다(cyber 0.5.10부터. s1 검사 3e, 3e2). 기다리는 동안 울린 벽시계의 interrupt는 resume이 지우므로, 타이머 스레드가 표시를 남기고 대기 루프가 resume 전에 보고 abandon한다(s1 검사 3e3).
  - 요청은 태그로 찾고 포인터로 찾지 않는다. 스크립트가 await하지 않고 버린 미완료 Future는 바로 해제되고 그 주소가 다음 cl_future_new에 다시 쓰일 수 있다. 완료시킬 Future는 cl_vm_pending_future(s)가 주므로 호스트는 포인터를 보관하지 않는다. tars-agent v1은 eval이 지금 기다리는 Future만 완료시키므로 retain이 필요 없다. 기다리지 않는 Future를 미리 완료시키려면 retain하고, 완료 뒤나 CL_SUCCESS 뒤에 놓고, panic, interrupt, abandon, reset 뒤에는 놓지 않고 잊는다(그 eval의 힙이 통째로 해제된다).
  - 취소 알림은 없다. 스크립트가 버린 요청은 호스트가 모른 채 남는다. 태그로 찾는 호스트는 eval이 끝날 때 요청 표를 비운다.
  - 래퍼 함수는 호스트 로더가 돌려주는 모듈 소스에 #[bind] 선언과 함께 둔다 (cyber examples/libcyber/host_await.c).
- fiber 안의 await와 scope 블록:
  - fiber 안에서 호스트 Future를 await해도 eval이 CL_AWAIT로 나가지 않는다. 그 fiber만 멈추고 resume은 .suspended를 돌려준다. eval이 나가는 것은 루트 맥락이 기다릴 때다: 루트의 await, Future.wait_any, Fiber.wait_ready(), scope 블록의 합류(Scope.join 포함). fiber를 직접 resume하는 루프가 Fiber.wait_ready()를 부르지 않으면 호스트는 Future를 완료할 기회를 얻지 못하고 스크립트는 연료, 시간 상한까지 돈다.
  - tars-agent에 주는 뜻: 모델이 능력 호출(호스트 모듈 소스의 동기 래퍼)을 fiber에 넣으면 승인 요청이 여럿 동시에 걸릴 수 있다. cl_vm_pending_futures가 그 전부를 준다. 하나를 완료하고 resume하면 남은 것으로 다시 CL_AWAIT가 온다. 루트가 기다리지 않고 스크립트가 끝나면 fiber는 취소되고 그 요청은 await되지 않은 채 남으므로, eval이 끝날 때 호스트가 완료하지 않은 요청을 버린다. 작업은 승인 뒤 호스트가 하므로 버려진 요청은 아무 일도 하지 않는다(승인 우회 없음). 결정은 ADR 0016.
  - scope |s|: 블록(구조적 동시성): s.start(func, {args})로 fiber를 시작하고 블록 끝에서 모두 끝나기를 기다린다. 하나가 오류를 내면 나머지를 취소하고 오류가 블록 밖으로 나간다. 블록의 s.start만 빌림 인자(&T, &&T)를 받고 그 밖의 Scope.start와 fiber f(&x)는 컴파일 오류다. s.spawn(func, {args})는 블록에 묶인 스레드를 시작하고(Future[T] 반환), 블록은 떠나는 모든 길에서 그 스레드가 끝나기를 기다린다. 오류 · 데드라인 · abort에서는 스레드도 기다리는 자리(await, time.sleep, 중첩 scope)에서 취소되고, 취소된 스레드의 future를 await하면 panic이다. 취소는 스레드가 다시 연 scope의 스레드까지 아래 전체에 한 번에 걸린다(cyber 0.5.12 뒤 master). 정리 코드(@deinit)는 그 전에 띄운 스레드를 await할 수 없고 새로 띄운 스레드는 취소되지 않는다. 블록 본문의 await는 deadline에 끊기지 않으므로 deadline 아래에서는 Scope.new() · join() 뒤에 결과를 받는다. var x T = undef(정리가 필요한 T)는 첫 대입 전까지 값이 없어 읽으면 오류이고 첫 대입은 선언한 블록에서 한다. deny_spawn은 s.spawn도 막는다. scope는 예약어다.
  - resume 뒤에는 목록을 다시 읽는다. 완료한 Future의 fiber가 다음 요청을 내면 새 Future가 들어온다. 중첩된 scope 블록의 Future도 같은 목록에 평평하게 들어오고 어느 것을 먼저 완료해도 된다.
  - 모델이 쓰는 코드의 함정: out.* += fut.await()는 await 전에 out.*를 읽어 여러 fiber가 같은 값에 더하면 덮어쓴다(v := fut.await() 뒤에 out.* += v). suspend만 반복하는 fiber와 Future를 기다리는 fiber가 한 블록에 섞이면 eval이 나가지 않고 연료 상한까지 돈다. @deinit 안에서 suspend, await를 쓰지 않는다.
  - Fiber.cancel(), Fiber.waiting(), Fiber.wait_ready(), Scope(new, start, join, active, abort). 진행 중인 fiber의 소멸은 panic이 아니라 취소다(들어가 있는 호출이 바로 반환하고 값은 해제, @deinit 포함). ^T 참조의 @deinit 안에서 멈춘 fiber는 취소할 수 없고 소멸은 panic이다.
- spawn 스레드의 await는 main과 같이 블록한다. 연료는 스레드마다 따로 센다. CLEvalConfig, CLCompileConfig의 deny_spawn을 켜면 표준 모듈이 아닌 chunk의 spawn이 컴파일 오류이고 호스트 함수는 eval 스레드에서만 불린다. fiber와 scope 블록은 그대로 쓴다.
- 심볼 조회(cl_vm_set_symbol_info, cl_vm_symbol_at 등)는 언어 서버용이다. tars-agent가 쓸 수 있는 것은 검증 뒤의 cl_vm_symbol_hints(쓰지 않는 함수 안 지역)이고, 모델에게 넘길지는 평가로 정한다(아래 "M0에서 확인한 것", 검토 9절 18, TODO E). 그 밖의 조회는 쓰지 않는다.
- CLI는 표준 모듈을 실행 파일에 내장해 cyber 파일 하나다. 오류 위치는 core:196:5처럼 모듈 이름으로 찍힌다. tars-agent는 CLI를 쓰지 않고 libcyber를 정적 링크한다. tars devlayer의 CLI 번들은 기준 빌드보다 옛 판이다.

## 없는 것

- c 모듈을 로더에서 빼는 길. math가 c를 쓰므로 뺄 수 없다. 대신 deny_ffi가 표준 모듈이 아닌 chunk의 `use c`와 `#[extern]`을 컴파일 오류로 막고, deny_raw_ptrs와 -Dffi=false가 포인터 함수와 extern 호출을 막는다 (05).

## M0에서 확인한 것 (기준 빌드 0.5.17-DEV `60292ebf`, 스파이크 1과 2. 상세는 docs/spikes/2026-11-14-m0-spikes-review.md)

- build.zig.zon 의존에서 `b.dependency("cyber", .{ .target, .optimize, .static = true, .dev = false }).artifact("cyber")`로 정적 라이브러리를 받고, cyber.h는 그 아티팩트의 include 경로로 따라온다(C 파일의 `#include "cyber.h"`로 확인). 버전 문자열은 버전 번호에 의존 인자 `dev`(기본 true면 `-DEV`), `build`, `commit`을 붙여 찍는다(커밋은 소스에서 읽지 않는다). `dev = false`로 `build`, `commit`을 넘기지 않으면 `Cyber 0.4.15 build-0-local`이다. ffi는 기본 false다. Zig 0.17.1에는 @cImport가 없어 Zig 쪽 바인딩은 translate-c 패키지나 손으로 쓴 extern으로 만든다.
- 능력이 `Future[!str]`을 돌려주고 str 값이나 오류로 완료한다(fs.read, proc.exec).
- 능력이 `Future[!void]`를 돌려주고 값 없이 `cl_future_complete(vm, f, null)`로 완료한다(s1, s2의 fs.write. s1 검사 3이 승인 둘을 이것으로 완료한다). 오류 완료는 `!str`과 같다.
- 검증은 세션 VM에서 바로 한다. 보통의 컴파일 실패 뒤에는 같은 VM의 다음 검증과 실행이 된다. 모듈 소스가 실패한 뒤 다음 use에서 다시 불러온다. 이스케이프 오류(`\|`, `\xZZ`)는 위치 있는 컴파일 오류이고 세션이 남는다.
- `'\0'`은 NUL이다. 타입 없는 목록 리터럴은 원소를 첫 원소의 타입으로 바꾸지 않는다(`{1, 'a'}`는 컴파일 오류).
- 목록 참조에 대한 `+=`(`out := ^[]str{}` 뒤 `out += 'x'`)는 검증이 잡는 컴파일 오류이고 `out.* += 'x'`로 쓴다.
- core의 함수를 가릴 필요는 보이지 않았다. 로더는 허용 목록이다: core, meta, c, math, json, toon, regex, peg, time, path, random, numeric, test(ADR 0024, 0025, 0026, 0027, 0028, 0032, 0034). 로더와 resolver는 스크립트의 use와 모듈 안의 use를 구별하지 못한다(math의 `#c.include`는 `curUri`가 스크립트인 채로 c를 resolve한다). 그래서 의존 모듈 meta와 c를 넣는다. c를 막으면 `use math`가 실패한다.
- 패키지에 `docs/agent-guide.md`와 `docs/api.json`이 있다. api.json은 항목마다 `module`이 있고 `version`은 `source`다. `cyber doc --api <module>`이 같은 소스를 찍는다. 다섯 모듈(json, toon, regex, peg, time)은 함수 67개, 타입 24개, 시그니처만 모으면 약 6.8 KB다. `path`(ADR 0027)가 함수 9개, 약 0.2 KB를 더한다(s1 검사 0b, 여섯 모듈 함수 76개).
- x86_64 AVX2 빌드에서 128바이트 이상인 문자열의 한 바이트 검색(`s.index('\n')`, 그 위의 `split`)은 cyber F-160의 수정이 든 빌드에서만 맞는 위치를 돌려준다. tars 게스트(x86_64 Linux)의 기준 빌드는 0.4.14 이상이어야 한다.
- c가 실리기 전에 `#[extern]` 함수를 쓴 스크립트는 선언 위치의 컴파일 오류다(``An `#[extern]` function needs the `c` module. Add `use c`.``). 검증과 eval 모두 CL_ERROR_COMPILE이고 다음 eval은 세션을 이어 간다(s1 검사 7h).
- `Slice`의 크기를 바꾸는 메서드(`append`, `insert`, `remove`, `clear`, `size_down`, `size_up`)는 받는 변수를 제자리에서 바꾸고 아무것도 돌려주지 않는다. 새 목록은 `appended`, `inserted`, `removed`, `+`다. 옛 꼴 `xs = xs.append(v)`는 고칠 꼴을 말하는 컴파일 오류다. 세션의 마지막 줄 `xs.append(v)`는 결과 없는 문장이다.
- `cl_vm_set_symbol_info`를 켜고 검증하면 `cl_vm_symbol_hints`가 추론된 지역 타입, `scope` 출구, 쓰지 않는 지역과 `use`를 준다. 실패한 검증 뒤에는 쓰지 않는 이름을 내지 않는다. 세션의 최상위 지역도 unused로 나오므로 호스트가 거른다(s1 검사 7i).
- 표준 모듈 `time`은 시계(`time.now()`, `time.monotonic()`)와 시스템 파일(`time.zone(name)`의 zoneinfo 폴더, `time.local()`의 `TZ`와 `/etc/localtime`)을 능력을 거치지 않고 읽는다. 허용한다(ADR 0024). 시각 읽기는 세션 기록에 남지 않는다. json, toon, regex, peg도 허용한다(ADR 0025). 스파이크의 호스트 로더가 막는 것은 io, cy다. test는 연다(ADR 0028, s1 검사 7a4).
- deny_spawn으로 spawn은 eval과 검증에서 컴파일 오류이고, scope 블록의 동시 승인은 그대로 된다. 호스트 함수가 매개변수를 반환 슬롯보다 먼저 읽어도 직접 호출, 함수 포인터 값, 함수 union 값, sort가 부르는 경로에서 맞는 값이다(검사 6m).
- deny_raw_ptrs와 호스트 모듈 선언은 함께 동작한다.
- 최상위 빌림(`b := &counts`)은 persist_main 세션에서 `A top level variable of the REPL cannot keep a borrow ...` 오류다. 세션의 캡처 오류 문구는 `^T` 선언을 권하고 빌림은 함수 안에서 하라고 한다.
- x86_64-linux-gnu 교차 빌드가 macOS에서 의존의 아티팩트로 된다. tars 게스트에서의 실행은 이 기준 빌드로 확인하지 않았다.
- mimalloc은 FFI를 끈 라이브러리 빌드에 들어가지 않는다.
- 열린 cyber 요청은 없다. 0.4.17에서 찾은 결함(세션에서 `[]Array[T]`를 쓴 스크립트가 검증에 실패하면 다음 `cl_vm_validate`가 세그폴트로 호스트 프로세스를 끝낸다)은 0.4.18에서 고쳐졌다(s1 검사 7j, 2026-11-22). `[]T`는 `NoCopy` 원소를 받지 않고 문구가 `Array[Array[T]]`를 말한다. 빌린 목록의 `for a |x|:`는 스스로 역참조한다. 0.4.16 비교 회차의 문구 넷은 0.4.17에서 고치는 법을 말한다. 0.4.17에서 `NoCopy` 값은 함수 안에서 `move` 없이 이동하지만, 세션의 최상위 변수는 다음 실행이 읽으므로 `move`를 적어야 한다. 0.4.16의 `CLReport`에는 컴파일러가 아는 고칠 편집(`has_fix`, `fix_pos`, `fix_end_pos`, `fix_text`)이 있고 구조체 크기가 바뀌었다. 호스트는 새 헤더로 다시 빌드한다. 오류 복구를 켜면 한 본문의 오류도 모두 온다(검사 6o). 크기를 바꾸는 `[]T` 메서드의 결과를 버린 호출(`_ = out.remove(i)`)은 제자리 문장이나 `removed`를 말하는 컴파일 오류다(설치된 CLI로 확인, 2026-11-20). 인덱스, 슬라이스 경계, 대입 값의 인자 불일치 문구에 내부 이름(`@index`, `@slice`, `@set_index`, `@index_addr`)이 나오지 않는다.

## cyber에서 만들 것 (ADR 0010)

필요한 것은 cyber에 만든다. 두 번째 fork는 만들지 않고 soomtong/cyber 한 곳에서 한다. 항목마다 필요의 증거를 적는다. 증거 없는 항목은 올리지 않는다.

| 순서 | 항목 | 필요의 증거 | 메모 |
|---|---|---|---|
| C1 (기준 빌드에 있음, 허용) | json 모듈: parse, stringify, 값 트리 | 평가 과제의 다수가 JSON을 다룬다. 설정 파일, API 응답, 도구 출력 | 깊이와 크기 상한. 값 타입은 복사 가능한 부분집합 안에서 다룰 수 있어야 한다 |
| C1 (기준 빌드에 있음, 허용) | toon 모듈: encode, decode, from_json, to_json | 토큰 절약. 스크립트가 구조화된 결과(파일 목록, 검색 결과 같은 균일한 객체 배열)를 모델에게 돌려줄 때 JSON보다 적은 토큰으로 싣는다 | 값 트리는 json 모듈의 것을 쓴다. 깊이와 크기 상한 |
| C2 (기준 빌드에 있음, 허용) | regex 모듈 | 로그와 명령 출력에서 값 뽑기. str 메서드만으로는 스크립트가 길어진다 | 역추적 없는 엔진(선형 시간), 직접 쓴다. 문법은 ripgrep 기본 문법의 부분집합 |
| C2 (기준 빌드에 있음, 허용) | time 모듈 | 파일 시각 비교, 기록의 날짜 계산 | time은 시계를 읽고(`time.now()`) IANA 시간대를 시스템 파일에서 읽는다. 허용하고 clock.now는 두지 않는다(ADR 0024). 리플레이가 필요해지면 시계 원천을 호스트가 주는 임베딩 옵션을 요청할 수 있다 |
| C3 | 임베딩 옵션: 모듈 허용 표, `os`를 호스트 콜백으로 | 05 문서 1층. 허용 목록은 지금 호스트 로더로 된다(의존 모듈 meta, c 포함). 호스트 resolver(`curUri`)로 스크립트의 use만 가릴 수 있다(meta, c를 스크립트에서 빼고 math는 허용, 05 1층). `os` 콜백은 ADR 0026의 방향 D | 모듈 허용 표는 CLEvalConfig 필드를 만들지 않는다(resolver로 된다) |
| 수시 | 프로세스를 죽이는 경로 수정 | 세션의 crash/ 디렉터리가 재현 사례를 준다 | cyber의 발견 이슈 기록 절차를 따른다 |
| 조건부 | 문자열, Array, Map 보강 | 평가의 실패 유형에서 "있을 줄 알고 부른 메서드"가 반복되면 | 모델의 기대에 맞추는 쪽이 안내로 가르치는 것보다 싸다 |

표준 모듈의 조건: 신뢰하지 않는 스크립트가 부르므로 입력 크기에 대해 시간과 메모리가 예측 가능해야 한다. 할당은 VM 메모리 상한 아래, 긴 루프는 연료 검사점을 지난다. 누수 검사 allocator 테스트를 붙인다. 라이브러리 로더와 CLI 양쪽에 같은 이름으로 싣는다.

## 위험과 대응

| 위험 | 대응 |
|---|---|
| 모델이 Cyber를 틀린다 | 부분집합 안내, validate 뒤 구조화된 오류(cl_vm_compile_error) 되돌림, 평가와 통과 기준(13), 못 넘으면 direct 모드 |
| 컴파일러 abort가 남아 있을 수 있다 | 실행 전 기록, crash/ 보관, --continue. 비율을 재서 프로세스 분리 판단 |
| 능력 안에서 막히면 못 끊는다 | 능력마다 시간 제한과 취소 플래그 확인. 승인 대기는 VM 밖에서 한다 (ADR 0011) |
| upstream이 멈춰 있다 | fork가 유일한 유지 주체다. 없는 것은 직접 만든다 (ADR 0010). cyber는 가장 새 빌드를 따르고(ADR 0023) build.zig.zon이 받은 커밋과 해시를 적는다. 새 빌드를 받을 때마다 예제 테스트와 평가를 돌린다 |
| 표준 모듈을 만드는 일이 에이전트 일정을 민다 | 필요의 증거가 있는 것만, 평가가 필요로 하는 순서로 (C1이 평가 앞) |
