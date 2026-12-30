# 내장 능력

원칙: 전용 능력 소수와 프로세스 실행. 역할이 겹치는 능력은 만들지 않고 사양에 이웃과의 경계를 적는다. 시그니처는 본체의 caps 단계와 평가(E, 13)에서 확정한다.

## v1 목록

표의 시그니처는 모델이 보는 시그니처다. `= 값`은 생략할 수 있는 인자와 그 값을 뜻하는 표기다. Cyber에는 기본값 매개변수가 없으므로, 생략할 인자가 하나면 인자 수가 다른 래퍼 둘로, 둘 이상(fs.read, fs.search, net.fetch)이면 필수 인자만 받는 꼴과 옵션 구조체를 받는 꼴로 선언한다(03 "모델이 보는 시그니처와 바인딩"). 반환의 `!T`도 모델이 보는 것이고 바인딩은 `Future[!T]`를 돌려준다(03). 구조체 반환(`!Stat`, `!ExecResult`, `!HttpResult`)과 `![]str`의 Future 완료는 runtime 단계의 첫 검사로 확인한다(03, TODO M1).

| 능력 | 등급 | 요약 |
|---|---|---|
| fs.read(path, offset = 0, limit = 2000) -> !str | read | 줄 번호를 붙여 반환 |
| fs.list(path = '.') -> ![]str | read | 디렉터리 한 층. 디렉터리는 끝에 / |
| fs.glob(pattern, path = '.') -> ![]str | read | 수정 시각 최신순, 상한 200 |
| fs.stat(path) -> !Stat | read | 종류, 크기, mtime |
| fs.search(pattern, path = '.', glob = '', max = 200) -> !str | read | 내용 검색. path:line: text |
| fs.edit(path, old, new, replace_all = false) -> !str | write | 문자열 정확 치환 |
| fs.write(path, content) -> !str | write | 신규 생성 또는 전체 교체 |
| proc.exec(argv, timeout_ms = 120000, sandbox = true) -> !ExecResult | exec | 셸 없이 실행. stdout, stderr, code. sandbox = false는 늘 ask (05) |
| proc.sh(cmd, timeout_ms = 120000, sandbox = true) -> !ExecResult | exec | /bin/sh -c. 파이프와 리다이렉션이 필요할 때만 |
| proc.start(argv, sandbox = true) -> !int | exec | 백그라운드 작업 ID |
| proc.output(id) -> !str | read | 새 출력과 상태 |
| proc.kill(id) -> !str | exec | 하네스가 시작한 작업만 |
| net.fetch(url, method = 'GET', body = '') -> !HttpResult | net | 상태, 본문(상한) |
| ui.ask(question, options) -> !str | ui | 사용자에게 선택지를 묻는다 |
| ui.todo(items) -> !str | ui | 할 일 목록 전체를 교체한다 |
| memo.set(key, value) -> !str, memo.get(key) -> !str | pure | 변수 초기화와 재개에도 남는 메모 |
| help(name = '') -> str | pure | 목록, 한 능력의 전체 사양, Cyber 안내의 한 주제, 한 표준 모듈의 API (ADR 0033) |

## os 대신 능력으로 (ADR 0026)

스크립트에 `os`를 열지 않는다. `os`가 하던 일 가운데 쓸모 있는 것은 능력으로 메운다. 아래는 후보이고 지금은 `proc.exec`로 된다. 위 원칙(역할이 겹치는 능력은 만들지 않는다)과 평가의 실패 유형을 보고 본체의 caps 단계에서 정한다.

| os | 후보 |
|---|---|
| read_file, write_file, file_info, open_dir | 있음: fs.read, fs.write, fs.stat, fs.list |
| create_dir | fs.mkdir |
| remove_file, remove_dir | fs.remove (write 등급, 작업 디렉터리 안) |
| copy_file, 이름 바꾸기 | fs.copy, fs.move |
| get_env | env.get (read 등급. deny 규칙으로 비밀 변수를 가린다) |
| cwd | 시스템 프롬프트의 환경 줄 (06), 또는 fs.cwd |
| exec | 있음: proc.exec |
| set_env, chdir, exit, malloc, free | 만들지 않는다. 하네스 프로세스를 바꾼다 |

## 능력별 메모

fs.read
- 줄 번호는 항상 붙인다. 2,000줄이나 상한을 넘으면 절단 사실과 다음 offset을 알린다.
- 읽은 파일을 세션의 파일 상태에 기록한다 (03).

fs.search
- 구현은 ripgrep 프로세스다. tars devlayer에 있다. 없으면 시작할 때 알리고 능력을 싣지 않는다.
- pattern은 ripgrep 정규식이다. 사양에 적는다.
- .gitignore를 따른다. 결과 상한을 넘으면 파일별 건수로 요약한다.

fs.edit
- old가 정확히 일치하는 곳이 없으면 정규화한 텍스트에서 한 번 더 찾는다 (ADR 0021). 정규화: NFKC, 줄 끝 공백 제거, 둥근 따옴표를 ' "로, 대시와 하이픈 종류(U+2010~2015, U+2212)를 -로, 특수 공백(U+00A0, U+2002~200A, U+202F, U+205F, U+3000)을 공백으로. 정규화한 쪽에서 찾았으면 그 줄들만 정규화한 내용 위에서 바꾸고 나머지 줄은 원문 그대로 둔다. 결과에 정규화로 찾았다고 적는다.
- 그래도 없으면 실패. 여러 곳이면 실패하고 일치 개수를 알린다 (replace_all = true 제외).
- 파일의 줄바꿈 형식(LF, CRLF)을 보존한다. 찾기는 LF로 맞춘 내용에서 하고, 쓸 때 원래 형식으로 되돌린다.
- 전제: 같은 세션에서 fs.read 선행, 읽은 뒤 파일이 바뀌지 않았을 것.
- 결과로 바뀐 줄 범위와 앞뒤 몇 줄을 돌려준다. 다시 읽지 않아도 된다.
- 승인 프롬프트는 diff를 보인다.

fs.write
- 기존 파일을 덮어쓰려면 fs.read가 선행해야 한다. 부모 디렉터리는 만든다.

proc.exec, proc.sh
- 둘로 나눈 이유는 권한이다. proc.exec는 인자 배열이 그대로 실행되므로 규칙을 인자 앞부분에 정확히 맞출 수 있다 (git status 허용 등). proc.sh는 문자열을 셸이 해석하므로 하네스가 뜻을 판정하지 않는다. 문자열 전체가 허용 규칙과 일치하거나 샌드박스 안일 때만 자동 허용한다 (05).
- CodeAct에서는 파이프의 대부분이 필요 없다. 출력 가공은 스크립트가 한다. 사양에 proc.exec를 먼저 쓰라고 적는다.
- 출력은 stdout과 stderr를 따로 모으고 각각 능력 반환 상한(03, 1 MiB)을 따른다.
- 스텝 벽시계는 이 호출 안의 시간을 세지 않는다. timeout_ms가 이 호출의 상한이다 (02).

net.fetch
- http, https만. 본문 상한 기본 100,000자. HTML은 텍스트로 줄이지 않고 그대로 준다 (v1).
- 이 능력이 한 번이라도 불리면 세션에 외부 입력 표시가 선다 (05 프롬프트 인젝션).

ui.ask
- 승인과 별개의 질문 채널이다. 선택지 2~4개와 직접 입력. 대기는 승인과 같은 CL_AWAIT 경로이고 루프의 바닥에서 묻는다(03, ADR 0011). 헤드리스에서는 오류 값을 돌려준다.

ui.todo
- 목록 전체를 받는다. 항목은 내용과 상태(pending, doing, done). 프런트엔드가 그리고, 컴팩션 요약과 재개에 실린다.

memo
- 호스트가 보관하고 세션 파일에 기록한다. 값 상한 10,000자.
- 변수는 panic과 인터럽트에 초기화되므로, 여러 스텝에 걸쳐 남길 값은 여기에 둔다.

## 능력이 아닌 것: Cyber 표준 모듈 (ADR 0010)

세계에 닿지 않는 순수 계산은 능력이 아니라 cyber 표준 모듈이다. 게이트와 감사 기록을 지나지 않는다. 없는 것은 soomtong/cyber에 만든다 (08 문서의 목록).

| 모듈 | 내용 | 상태 |
|---|---|---|
| core, math | 문자열, Array, Map, 수학 | 있음. 허용 (ADR 0026) |
| json | parse, stringify, 값 트리 타입과 접근 함수 | 있음. 허용 (ADR 0025) |
| toon | encode, decode, JSON과 변환. 값 트리는 json의 것 | 있음. 허용 (ADR 0025) |
| regex | 컴파일, 찾기, 모두 찾기, 치환, 나누기. 역추적 없는 엔진 | 있음. 허용 (ADR 0025) |
| peg | 파싱 표현 문법(PEG)의 컴파일과 매치 | 있음. 허용 (ADR 0025) |
| time | 시계(`now`, `monotonic`), 유닉스 시각과 달력 날짜 변환, IANA 시간대, ISO 8601 형식과 해석, 기간 계산 | 있음. 허용 (ADR 0024) |
| path | join, base, dir, ext, stem, normalize, is_absolute. 경로 문자열만 다루고 파일 시스템을 보지 않는다 | 있음. 허용 (ADR 0027) |
| random | int, float, uniform, chance, normal, choice, shuffle, seed, 따로 드는 `Rng`, 보안 secure_bytes, secure_int, token_hex. 같은 시드는 같은 수열 | 있음. 허용 (ADR 0032) |
| numeric | 1 · 2차원 `float`, `int`, `f32` 배열: vector, matrix, from_rows, take, 원소별 산술, 마스크, 축별 통계, dot, matmul | 있음. 허용 (ADR 0034) |
| test | assert, eq, eq_type, eq_slice, eq_span, eq_near, fail. 실패한 검사는 panic이다 | 있음. 허용 (ADR 0028) |

- 시그니처는 cyber 쪽 설계에서 정한다. 기준은 모델이 다른 언어에서 익힌 모양에 가깝게 하는 것이다.
- 시계 읽기는 능력이 아니다. `time`이 시계와 zoneinfo를 직접 읽는다. 시각 읽기는 세션 기록에 남지 않는다 (ADR 0024).
- fs.search의 pattern은 ripgrep 정규식이고 regex 모듈과 문법이 다를 수 있다. 차이를 사양에 적고, 가능하면 regex 모듈의 문법을 ripgrep 기본 문법의 부분집합으로 잡는다.

## 후속 능력

| 능력 | 등급 | 조건 |
|---|---|---|
| agent.run(prompt) -> !str | exec | 서브에이전트. 별도 VM과 히스토리, 요약만 반환 |
| mcp.서버.도구 | 서버 설정, 없으면 exec | MCP 클라이언트 (06) |
| tars.window.list, tars.window.focus | read, ui | tars 터미널에 제어 채널이 생긴 뒤 |
| tars.terminal.read, tars.terminal.send | read, exec | 위와 같음 |
| tars.notify | ui | 위와 같음 |
| tars.service.status(name) | read | tars-service 조회 |

tars.* 능력은 모의 구현을 만들지 않는다. 실제 상대가 없는 모의는 검증하는 것이 없다. tars-linux 쪽 서브프로젝트로 제어 채널을 설계한 뒤 함께 만든다.
