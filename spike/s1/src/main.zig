// 스파이크 1: 호스트 경계. 버리는 코드다.
// Zig 호스트가 libcyber VM을 띄우고, 능력(호스트 함수)을 꽂고, 상한을 걸고,
// 승인 대기(CL_AWAIT)를 VM 밖에서 처리하는 흐름을 항목별로 확인한다.
// 결과 해석은 docs/spikes/ 의 검토 문서에 있다.
const std = @import("std");
const c = @import("cyber_c");

var g_io: std.Io = undefined;
var g_gpa: std.mem.Allocator = undefined;

// ---------- 작은 도우미 ----------

fn B(s: []const u8) c.CLBytes {
    return .{ .ptr = @constCast(s.ptr), .len = s.len };
}
fn S(b: c.CLBytes) []const u8 {
    if (b.len == 0) return "";
    return b.ptr[0..b.len];
}

// print 가로채기: 스크립트의 출력은 여기 모인다. 에이전트에서는 이것이 tool_result가 된다.
var g_out: std.ArrayList(u8) = .empty;
fn printer(_: ?*c.CLThread, str: c.CLBytes) callconv(.c) void {
    g_out.appendSlice(g_gpa, S(str)) catch {};
}

// ---------- 요청 표 (ADR 0011) ----------
// 능력은 일을 하지 않고 요청만 적은 뒤 미완료 Future를 돌려준다.
// Future의 태그가 요청 번호다(1부터). 호스트는 Future 포인터를 보관하지 않는다.

const Kind = enum { read, write, exec };
const Request = struct {
    kind: Kind,
    a: []u8, // 경로 또는 명령
    b: []u8, // 쓸 내용
    done: bool = false,
};
var g_reqs: std.ArrayList(Request) = .empty;
var g_calls: usize = 0; // 능력이 불린 횟수

// 문자열 결과는 Future[!str]을 str 값으로 완료한다. 값은 Future가 소유한다.
fn completeStr(vm: ?*c.CLVM, f: *c.CLFuture, data: []const u8) void {
    const s = c.cl_str_init(c.cl_vm_main_thread(vm), B(data));
    _ = c.cl_future_complete(vm, f, &s);
}

fn clearRequests() void {
    for (g_reqs.items) |r| {
        g_gpa.free(r.a);
        g_gpa.free(r.b);
    }
    g_reqs.clearRetainingCapacity();
}

fn takeStr(t: ?*c.CLThread) []u8 {
    // str 매개변수는 호출한 쪽이 빌려 준다. 함수가 돌아올 때까지만 유효하므로 복사하고, 놓지 않는다.
    return g_gpa.dupe(u8, S(c.cl_str_bytes(c.cl_thread_str(t)))) catch unreachable;
}

fn newRequest(t: ?*c.CLThread, ret: *c.CLValue, future_spec: []const u8, kind: Kind, a: []u8, b: []u8) ?*c.CLFuture {
    const vm = c.cl_thread_vm(t);
    const future_t = c.cl_find_type(vm, B(future_spec));
    g_reqs.append(g_gpa, .{ .kind = kind, .a = a, .b = b }) catch unreachable;
    const tag: u64 = g_reqs.items.len;
    const f = c.cl_future_new(t, future_t, tag);
    ret.* = @intFromPtr(f);
    g_calls += 1;
    return f;
}

// 등급 read: 승인이 필요 없다. 호스트 함수 안에서 바로 일을 하고 완료된 Future를 돌려준다.
fn cap_read(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const ret: *c.CLValue = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(c.CLValue))));
    const path = takeStr(t);
    const f = newRequest(t, ret, "Future[!str]", .read, path, g_gpa.dupe(u8, "") catch unreachable);
    completeRequest(c.cl_thread_vm(t), f.?, true);
    return c.CL_RET_OK;
}

// 등급 write: 요청만 적고 미완료 Future를 돌려준다. 실제 쓰기는 승인 뒤 루프가 한다.
fn cap_write(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const ret: *c.CLValue = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(c.CLValue))));
    const path = takeStr(t);
    const text = takeStr(t);
    _ = newRequest(t, ret, "Future[!void]", .write, path, text);
    return c.CL_RET_OK;
}

// 등급 exec: 같은 모양. 프로세스 실행은 승인 뒤 루프가 한다.
fn cap_exec(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const ret: *c.CLValue = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(c.CLValue))));
    const cmd = takeStr(t);
    _ = newRequest(t, ret, "Future[!str]", .exec, cmd, g_gpa.dupe(u8, "") catch unreachable);
    return c.CL_RET_OK;
}

// 기본값 매개변수 확인용: limit을 그대로 돌려준다.
fn cap_peek(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const ret: *i64 = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(i64))));
    const path = takeStr(t);
    g_gpa.free(path);
    ret.* = c.cl_thread_int(t);
    return c.CL_RET_OK;
}

// 승인된(또는 승인이 필요 없는) 요청의 실제 작업. 세계에 닿는 코드는 여기 한 곳뿐이다.
fn completeRequest(vm: ?*c.CLVM, f: *c.CLFuture, approved: bool) void {
    const tag = c.cl_future_tag(f);
    const req = &g_reqs.items[tag - 1];
    req.done = true;
    if (!approved) {
        _ = c.cl_future_complete_error(vm, f, c.cl_error(vm, B("Denied")));
        return;
    }
    switch (req.kind) {
        .read => {
            const data = std.Io.Dir.cwd().readFileAlloc(g_io, req.a, g_gpa, .limited(1 << 20)) catch {
                _ = c.cl_future_complete_error(vm, f, c.cl_error(vm, B("NotFound")));
                return;
            };
            defer g_gpa.free(data);
            completeStr(vm, f, data);
        },
        .write => {
            std.Io.Dir.cwd().writeFile(g_io, .{ .sub_path = req.a, .data = req.b }) catch {
                _ = c.cl_future_complete_error(vm, f, c.cl_error(vm, B("WriteFailed")));
                return;
            };
            _ = c.cl_future_complete(vm, f, null);
        },
        .exec => {
            const r = std.process.run(g_gpa, g_io, .{ .argv = &.{ "/bin/sh", "-c", req.a } }) catch {
                _ = c.cl_future_complete_error(vm, f, c.cl_error(vm, B("ExecFailed")));
                return;
            };
            defer g_gpa.free(r.stdout);
            defer g_gpa.free(r.stderr);
            completeStr(vm, f, r.stdout);
        },
    }
}

// ---------- 호스트 로더 ----------
// 스크립트의 `use fs`가 여기로 온다. 호스트 모듈은 #[bind] 선언과 동기 래퍼를 소스로 돌려준다.
// 모델에게는 래퍼(fs.read, fs.write)만 보이고, 멈췄다 재개되는 것은 모른다.

const fs_src =
    \\#[bind] fn read_async(path str) -> Future[!str]
    \\#[bind] fn write_async(path str, text str) -> Future[!void]
    \\#[bind] fn peek(path str, limit int = 100) -> int
    \\fn read(path str) -> !str:
    \\    return read_async(path).await()
    \\fn write(path str, text str) -> !void:
    \\    return write_async(path, text).await()
    \\
;
const fs_src_nodefault =
    \\#[bind] fn read_async(path str) -> Future[!str]
    \\#[bind] fn write_async(path str, text str) -> Future[!void]
    \\fn read(path str) -> !str:
    \\    return read_async(path).await()
    \\fn write(path str, text str) -> !void:
    \\    return write_async(path, text).await()
    \\
;
const proc_src =
    \\#[bind] fn exec_async(cmd str) -> Future[!str]
    \\fn exec(cmd str) -> !str:
    \\    return exec_async(cmd).await()
    \\
;

var g_fs_default_param = false;
var g_denied_modules: usize = 0;

fn loader(vm: ?*c.CLVM, mod: ?*c.CLSym, uri: c.CLBytes, res: [*c]c.CLLoaderResult) callconv(.c) bool {
    const name = S(uri);
    if (std.mem.eql(u8, name, "fs")) {
        c.cl_mod_add_func(mod, B("read_async"), .{ .ptr = @ptrCast(&cap_read), .kind = c.CL_BIND_FUNC_VM });
        c.cl_mod_add_func(mod, B("write_async"), .{ .ptr = @ptrCast(&cap_write), .kind = c.CL_BIND_FUNC_VM });
        if (g_fs_default_param) {
            c.cl_mod_add_func(mod, B("peek"), .{ .ptr = @ptrCast(&cap_peek), .kind = c.CL_BIND_FUNC_VM });
            res.*.src = B(fs_src);
        } else {
            res.*.src = B(fs_src_nodefault);
        }
        res.*.manage_src = false;
        return true;
    }
    if (std.mem.eql(u8, name, "proc")) {
        c.cl_mod_add_func(mod, B("exec_async"), .{ .ptr = @ptrCast(&cap_exec), .kind = c.CL_BIND_FUNC_VM });
        res.*.src = B(proc_src);
        res.*.manage_src = false;
        return true;
    }
    // 허용 목록 밖의 모듈은 싣지 않는다. 세계에 닿는 일은 능력으로만 한다 (ADR 0026).
    if (!isAllowedStd(name)) {
        g_denied_modules += 1;
        return false;
    }
    return c.cl_default_loader(vm, mod, uri, res);
}

/// 모듈 API를 모델에게 줄 모듈. 허용 목록에서 의존으로만 싣는 meta와 c, 그리고 core와 math는 뺀다.
fn isAllowedApi(name: []const u8) bool {
    for ([_][]const u8{ "json", "toon", "regex", "peg", "time", "path", "random", "numeric" }) |m| {
        if (std.mem.eql(u8, name, m)) return true;
    }
    return false;
}

/// 싣는 표준 모듈 (ADR 0026). 로더는 스크립트의 use와 모듈 안의 use를 구별하지 못하므로
/// 의존 모듈도 넣는다: meta(core, json, math가 쓴다), c(math가 쓴다. deny_raw_ptrs, deny_ffi, ffi=false로 무력하다).
/// test는 순수 Cyber 검사 함수라 연다(ADR 0028). random은 계산과 OS 엔트로피만 쓰고 의존은 math다(ADR 0032). numeric은 수의 배열과 통계이고 의존은 math다(ADR 0034). 그 밖(io, cy)은 싣지 않는다. os, libc, cli는 라이브러리의 기본 로더에 없다.
fn isAllowedStd(name: []const u8) bool {
    for ([_][]const u8{ "core", "meta", "c", "math", "json", "toon", "regex", "peg", "time", "path", "random", "numeric", "test" }) |m| {
        if (std.mem.eql(u8, name, m)) return true;
    }
    return false;
}


// ---------- 실행: 에이전트 루프의 "한 스텝"에 해당 ----------

const Policy = struct {
    deny_prefix: []const u8 = "\x00none",
    cancel_at: i64 = -1, // 몇 번째 승인 질문에서 취소(Esc)할지
};
var g_asked: std.ArrayList(u64) = .empty; // 승인을 물은 요청 번호의 순서
var g_abandoned_foreign = false;
/// 벽시계가 울렸다. eval이 멈춘 동안의 interrupt 요청은 resume이 지우므로 대기 루프가 이 표시를 본다.
var g_timed_out: std.atomic.Value(bool) = .init(false);

const Outcome = struct { code: c.CLResultCode, awaits: usize };

var g_deny_spawn = true;

fn evalConfig() c.CLEvalConfig {
    var cfg = std.mem.zeroes(c.CLEvalConfig);
    cfg.persist_main = true;
    cfg.deny_raw_ptrs = true;
    cfg.deny_ffi = true; // 스크립트의 #[extern], use c, cy.eval을 막는다 (cyber 0.5.0)
    cfg.deny_spawn = g_deny_spawn;
    return cfg;
}

extern fn inc_eval_config_size() usize;
extern fn inc_compile_config_size() usize;

fn run(vm: ?*c.CLVM, src: []const u8, policy: Policy) Outcome {
    g_out.clearRetainingCapacity();
    g_asked.clearRetainingCapacity();
    g_abandoned_foreign = false;
    g_timed_out.store(false, .monotonic);
    clearRequests();
    var res: c.CLEvalResult = undefined;
    var code = c.cl_vm_evalx(vm, B("main"), B(src), evalConfig(), &res);
    var awaits: usize = 0;
    var answered: i64 = 0;
    while (code == c.CL_AWAIT) {
        awaits += 1;
        // 기다리는 Future 전부를 읽고, 우리 요청(태그 != 0) 중 번호가 가장 작은 것 하나를 고른다 (ADR 0016).
        var buf: [32]?*c.CLFuture = undefined;
        const n = c.cl_vm_pending_futures(vm, @ptrCast(&buf), buf.len);
        var pick: ?*c.CLFuture = null;
        var pick_tag: u64 = 0;
        for (buf[0..@min(n, buf.len)]) |f| {
            const tag = c.cl_future_tag(f);
            if (tag == 0 or tag > g_reqs.items.len) continue;
            if (pick == null or tag < pick_tag) {
                pick = f;
                pick_tag = tag;
            }
        }
        if (pick == null) {
            // 스크립트가 직접 만든 Future다. 자는 fiber가 완료시킬 수 있으면 그 타이머까지 기다렸다 잇는다 (cyber 0.5.10).
            const next = c.cl_vm_next_timer(vm);
            if (next >= 0 and !g_timed_out.load(.monotonic)) {
                c.cl_vm_wait(vm, @min(next, 50 * std.time.ns_per_ms));
                if (!g_timed_out.load(.monotonic)) {
                    code = c.cl_vm_resume(vm, &res);
                    continue;
                }
            }
            // 타이머가 없으면 아무도 완료시킬 수 없으므로 버린다.
            g_abandoned_foreign = true;
            c.cl_vm_abandon(vm);
            code = c.CL_ERROR_INTERRUPT;
            break;
        }
        if (answered == policy.cancel_at) {
            c.cl_vm_abandon(vm);
            code = c.CL_ERROR_INTERRUPT;
            break;
        }
        answered += 1;
        g_asked.append(g_gpa, pick_tag) catch {};
        const req = g_reqs.items[pick_tag - 1];
        const approved = !std.mem.startsWith(u8, req.a, policy.deny_prefix);
        completeRequest(vm, pick.?, approved);
        code = c.cl_vm_resume(vm, &res);
    }
    return .{ .code = code, .awaits = awaits };
}

// 오류 요약은 검사 문구에 여러 번 쓰이고 언제 버려도 되는지 정하기 어렵다.
// 프로세스가 끝날 때 한꺼번에 놓는 arena에 복사한다.
var g_err_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
fn errorSummary(vm: ?*c.CLVM) []const u8 {
    const s = c.cl_vm_error_summary(vm);
    const copy = g_err_arena.allocator().dupe(u8, S(s)) catch "";
    c.cl_vm_freeb(vm, s);
    return copy;
}

fn firstLine(s: []const u8) []const u8 {
    const t = std.mem.trim(u8, s, " \n");
    return t[0 .. std.mem.indexOfScalar(u8, t, '\n') orelse t.len];
}

fn newVm() ?*c.CLVM {
    // 0.5.0부터 할당 실패는 abort가 아니라 NULL이다.
    const vm = c.cl_vm_init() orelse @panic("cl_vm_init: out of memory");
    c.cl_vm_set_loader(vm, loader);
    c.cl_vm_set_printer(vm, printer);
    return vm;
}

// ---------- 검사 목록 ----------

var g_pass: usize = 0;
var g_fail: usize = 0;
fn check(name: []const u8, ok: bool, comptime fmt: []const u8, args: anytype) void {
    if (ok) g_pass += 1 else g_fail += 1;
    std.debug.print("[{s}] {s}\n       ", .{ if (ok) "PASS" else "FAIL", name });
    std.debug.print(fmt, args);
    std.debug.print("\n", .{});
}

fn codeName(code: c.CLResultCode) []const u8 {
    return switch (code) {
        c.CL_SUCCESS => "SUCCESS",
        c.CL_AWAIT => "AWAIT",
        c.CL_ERROR_COMPILE => "COMPILE",
        c.CL_ERROR_PANIC => "PANIC",
        c.CL_ERROR_UNKNOWN => "UNKNOWN",
        c.CL_ERROR_INTERRUPT => "INTERRUPT",
        c.CL_ERROR_SUSPENDED => "SUSPENDED",
        else => "?",
    };
}

fn timerThread(vm: ?*c.CLVM, ms: i64) void {
    std.Io.sleep(g_io, .fromMilliseconds(ms), .awake) catch {};
    g_timed_out.store(true, .monotonic);
    c.cl_vm_interrupt(vm);
}

fn nowMs() i64 {
    return std.Io.Timestamp.now(g_io, .awake).toMilliseconds();
}

// 모듈 소스가 처음에는 컴파일에 실패하고 그 뒤에는 맞게 오는 로더. 실패한 모듈을 다음 use에서 다시 불러오는지 본다.
var g_flaky_calls: usize = 0;
fn flakyLoader(vm: ?*c.CLVM, mod: ?*c.CLSym, uri: c.CLBytes, res: [*c]c.CLLoaderResult) callconv(.c) bool {
    if (std.mem.eql(u8, S(uri), "flaky")) {
        g_flaky_calls += 1;
        res.*.src = B(if (g_flaky_calls == 1) "fn get() -> int:\n    return undefined_thing\n" else "fn get() -> int:\n    return 7\n");
        res.*.manage_src = false;
        return true;
    }
    return loader(vm, mod, uri, res);
}

// 재생: 파일에 든 스크립트들을 "\n=====\n"로 나눠 한 VM에서 차례로 validate, eval한다.
// 에이전트 세션과 같은 조건(persist_main, 검증 뒤 실행)에서 안내의 예제를 확인하는 데 쓴다.
fn replay(path: []const u8, no_validate: bool) void {
    const data = std.Io.Dir.cwd().readFileAlloc(g_io, path, g_gpa, .limited(1 << 20)) catch return;
    defer g_gpa.free(data);
    defer g_out.deinit(g_gpa);
    const vm = newVm();
    defer c.cl_vm_deinit(vm);
    var res: c.CLEvalResult = undefined;
    _ = c.cl_vm_evalx(vm, B("prelude"), B("use fs\nuse proc\n"), evalConfig(), &res);
    var it = std.mem.splitSequence(u8, data, "\n=====\n");
    var i: usize = 0;
    while (it.next()) |src| : (i += 1) {
        std.debug.print("script {d}: ", .{i});
        if (!no_validate) {
            const v = c.cl_vm_validate(vm, B(src));
            std.debug.print("validate={s} ", .{codeName(v)});
            if (v != c.CL_SUCCESS) {
                std.debug.print("| {s}\n", .{firstLine(errorSummary(vm))});
                continue;
            }
        }
        const r = run(vm, src, .{});
        std.debug.print("eval={s} 출력={s}", .{ codeName(r.code), std.mem.trim(u8, g_out.items, "\n") });
        if (r.code != c.CL_SUCCESS) std.debug.print(" | {s}", .{firstLine(errorSummary(vm))});
        std.debug.print("\n", .{});
    }
    std.debug.print("done\n", .{});
}

// 매개변수 먼저 읽기: cyber.h는 반환 슬롯(cl_thread_ret)을 매개변수 앞이나 뒤에 받아도 된다고 적는다.
// 매개변수를 먼저 읽는 호스트 함수를 호출 경로마다 불러 같은 값이 나오는지 본다(검사 6m).
fn cap_params_first(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const s = c.cl_thread_str(t);
    const ret: *i64 = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(i64))));
    ret.* = @intCast(S(c.cl_str_bytes(s)).len);
    return c.CL_RET_OK;
}
fn cap_less_params_first(t: ?*c.CLThread) callconv(.c) c.CLRet {
    const a = c.cl_thread_str(t);
    const b = c.cl_thread_str(t);
    const ret: *bool = @ptrCast(@alignCast(c.cl_thread_ret(t, @sizeOf(bool))));
    ret.* = std.mem.order(u8, S(c.cl_str_bytes(a)), S(c.cl_str_bytes(b))) == .lt;
    return c.CL_RET_OK;
}
fn orderLoader(vm: ?*c.CLVM, mod: ?*c.CLSym, uri: c.CLBytes, res: [*c]c.CLLoaderResult) callconv(.c) bool {
    if (std.mem.eql(u8, S(uri), "order")) {
        c.cl_mod_add_func(mod, B("first"), .{ .ptr = @ptrCast(&cap_params_first), .kind = c.CL_BIND_FUNC_VM });
        c.cl_mod_add_func(mod, B("less"), .{ .ptr = @ptrCast(&cap_less_params_first), .kind = c.CL_BIND_FUNC_VM });
        res.*.src = B("#[bind] fn first(s str) -> int\n#[bind] fn less(a str, b str) -> bool\n");
        res.*.manage_src = false;
        return true;
    }
    return loader(vm, mod, uri, res);
}
const order_forms = [_]struct { name: []const u8, src: []const u8, want: []const u8 }{
    .{ .name = "직접", .src = "use order\nprint(order.first('hello'))\n", .want = "5" },
    .{ .name = "함수 포인터 값", .src = "use order\ntype F = fn(str) -> int\nvar f F = order.first\nprint(f('hello'))\n", .want = "5" },
    .{ .name = "함수 union 값", .src = "use order\ntype F = fn(str) -> int\nvar g Func[F] = order.first\nprint(g('hello'))\n", .want = "5" },
    .{ .name = "sort", .src = "use order\nxs := {'b', 'c', 'a'}\nxs.sort(order.less)\nprint(xs)\n", .want = "{'a', 'b', 'c'}" },
};

// 힙 문자열: 리터럴은 버퍼가 없어 소유권 실수가 드러나지 않으므로 실행 중에 만든 문자열을 넘긴다(검사 6m2).
// 넘긴 문자열은 호출 뒤에 다시 읽는다. 호스트가 놓았다면 Debug로 빌드한 cyber가 double free로 멈춘다.
const heap_str_defs =
    \\use fs
    \\use proc
    \\use order
    \\fn once() -> !str:
    \\    path := '/tmp/tars-agent-s1/' + 'h'.repeat(40)
    \\    text := 'body '.repeat(20)
    \\    cmd := 'echo ' + 'e'.repeat(40)
    \\    fs.write(path, text)!
    \\    back := fs.read(path)!
    \\    said := proc.exec(cmd)!
    \\    n := order.first(text)
    \\    lt := order.less(path, text)
    \\    return '%{back == text} %{said.trim() == 'e'.repeat(40)} %{n} %{lt} %{path.len()} %{text.len()} %{cmd.len()}'
    \\
;
const heap_str_call = "print(once() !else 'ERR')\n";
const heap_str_want = "true true 100 true 59 100 45";

// spawn 관찰: 스레드 안의 능력 호출, 스레드 안의 무한 루프와 상한.
fn spawnProbe() void {
    g_deny_spawn = false;
    defer g_out.deinit(g_gpa);
    defer g_reqs.deinit(g_gpa);
    defer g_asked.deinit(g_gpa);
    const vm = newVm();
    defer c.cl_vm_deinit(vm);
    const r1 = run(vm,
        \\use fs
        \\fn work(p str) -> int:
        \\    t := fs.read(p) !else 'ERR'
        \\    return t.len()
        \\f := spawn work('/tmp/tars-agent-s1/in.txt')
        \\print(f.await())
        \\
    , .{});
    std.debug.print("A. spawn 안의 능력 호출: code={s} 출력={s} | {s}\n", .{ codeName(r1.code), std.mem.trim(u8, g_out.items, "\n"), if (r1.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });

    const vm2 = newVm();
    defer c.cl_vm_deinit(vm2);
    c.cl_vm_set_fuel(vm2, 1_000_000);
    const th = std.Thread.spawn(.{}, timerThread, .{ vm2, 500 }) catch unreachable;
    const t0 = nowMs();
    std.debug.print("B. spawn 안의 무한 루프 (연료 1,000,000, 타이머 500ms). 돌아오지 않으면 막을 수단이 없는 것이다...\n", .{});
    const r2 = run(vm2,
        \\fn spin(n int) -> int:
        \\    k := n
        \\    while true:
        \\        k += 1
        \\    return k
        \\f := spawn spin(0)
        \\print(f.await())
        \\
    , .{});
    th.join();
    std.debug.print("B. code={s} {d}ms | {s}\n", .{ codeName(r2.code), nowMs() - t0, firstLine(errorSummary(vm2)) });
    const r3 = run(vm2, "print('alive after spawn')\n", .{});
    std.debug.print("B. 다음 eval: code={s} 출력={s}\n", .{ codeName(r3.code), std.mem.trim(u8, g_out.items, "\n") });
}

pub fn main(init: std.process.Init) !void {
    g_io = init.io;
    g_gpa = init.gpa;
    const scratch = "/tmp/tars-agent-s1";
    std.Io.Dir.cwd().createDirPath(g_io, scratch) catch {};

    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len > 1 and std.mem.eql(u8, args[1], "replay")) return replay(args[2], args.len > 3);
    if (args.len > 1 and std.mem.eql(u8, args[1], "spawn")) return spawnProbe();

    // 앞선 실행이 남긴 파일이 검사를 속이지 않게 임시 폴더를 비우고 시작한다.
    std.Io.Dir.cwd().deleteTree(g_io, scratch) catch {};
    std.Io.Dir.cwd().createDirPath(g_io, scratch) catch {};

    const ver = c.cl_full_version();
    std.debug.print("libcyber: {s}\n\n", .{S(ver)});

    // 0. 빌드: 의존의 아티팩트로 링크하고, C 쪽은 그 include 경로로 cyber.h를 받는다
    check("0. 아티팩트 링크, 버전 문자열, #include \"cyber.h\"의 구조체 크기", std.mem.startsWith(u8, S(ver), "Cyber ") and inc_eval_config_size() == @sizeOf(c.CLEvalConfig) and inc_compile_config_size() == @sizeOf(c.CLCompileConfig), "version={s} CLEvalConfig C={d} Zig={d}, CLCompileConfig C={d} Zig={d}", .{ S(ver), inc_eval_config_size(), @sizeOf(c.CLEvalConfig), inc_compile_config_size(), @sizeOf(c.CLCompileConfig) });

    // 0b. 의존 패키지의 문서: 안내와 모듈 API를 빌드 때 읽고, API는 허용 목록의 모듈로 거른다
    {
        const guide = @embedFile("cyber_guide");
        var funcs: usize = 0;
        var types: usize = 0;
        var json_funcs: usize = 0;
        var version: []const u8 = "";
        const parsed = std.json.parseFromSlice(std.json.Value, g_gpa, @embedFile("cyber_api"), .{});
        if (parsed) |p| {
            defer p.deinit();
            version = g_gpa.dupe(u8, p.value.object.get("version").?.string) catch "";
            for (p.value.object.get("funcs").?.array.items) |f| {
                const m = f.object.get("module").?.string;
                if (isAllowedApi(m)) funcs += 1;
                if (std.mem.eql(u8, m, "json")) json_funcs += 1;
            }
            for (p.value.object.get("types").?.array.items) |ty| {
                if (isAllowedApi(ty.object.get("module").?.string)) types += 1;
            }
        } else |_| {}
        const has_host = std.mem.indexOf(u8, guide, "embedding host") != null;
        check("0b. 패키지의 agent-guide.md와 api.json을 빌드 때 읽고 모듈로 거른다", has_host and funcs > 0 and types > 0 and json_funcs > 0, "가이드 {d}B(임베딩 호스트 줄 {}), api.json version={s}, json·toon·regex·peg·time·path·random·numeric 함수 {d} 타입 {d} (json 함수 {d})", .{ guide.len, has_host, version, funcs, types, json_funcs });
    }

    // 1. 기본: eval, print 가로채기, 결과 값
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const t0 = nowMs();
        const r = run(vm, "print('hello')\n1 + 2\n", .{});
        var res: c.CLEvalResult = undefined;
        const code2 = c.cl_vm_evalx(vm, B("main"), B("40 + 2\n"), evalConfig(), &res);
        var desc: []const u8 = "";
        if (code2 == c.CL_SUCCESS and res.res != null) {
            const d = c.cl_value_desc(vm, res.res_t, res.res);
            desc = g_gpa.dupe(u8, S(d)) catch "";
            c.cl_vm_freeb(vm, d);
        }
        check("1. eval, print 가로채기, 마지막 표현식 값", r.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "hello\n") and std.mem.endsWith(u8, desc, "42"), "출력={s} 결과값={s} 첫 eval 포함 {d}ms", .{ std.mem.trim(u8, g_out.items, "\n"), desc, nowMs() - t0 });
    }

    // 2. 능력 호출: 승인이 필요 없는 read는 CL_AWAIT 없이 끝난다
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        try std.Io.Dir.cwd().writeFile(g_io, .{ .sub_path = scratch ++ "/in.txt", .data = "line1\nline2\nline3\n" });
        const r = run(vm,
            \\use fs
            \\text := fs.read('/tmp/tars-agent-s1/in.txt')!
            \\print(text.split('\n').len())
            \\
        , .{});
        check("2. fs.read (등급 read): 호스트 함수 안에서 완료된 Future", r.code == c.CL_SUCCESS and r.awaits == 0 and g_calls == 1, "code={s} awaits={d} 출력={s} | {s}", .{ codeName(r.code), r.awaits, std.mem.trim(u8, g_out.items, "\n"), if (r.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });

        const r2 = run(vm,
            \\use fs
            \\r := fs.read('/tmp/tars-agent-s1/none.txt') !else 'fallback'
            \\print(r)
            \\
        , .{});
        check("2b. 능력의 오류는 오류 값으로 돌아간다 (error.NotFound)", r2.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "fallback\n"), "code={s} 출력={s} | {s}", .{ codeName(r2.code), std.mem.trim(u8, g_out.items, "\n"), if (r2.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });
    }

    // 3. 승인 흐름: 승인, 거부, 취소
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const src =
            \\use fs
            \\fn save(names []str) -> int:
            \\    saved := 0
            \\    for names |name|:
            \\        try:
            \\            fs.write(name, 'data')!
            \\            saved += 1
            \\        else |err|:
            \\            print('not saved: %{name} (%{err})')
            \\    return saved
            \\print(save([]str{'/tmp/tars-agent-s1/a.txt', '/etc/tars-denied', '/tmp/tars-agent-s1/b.txt'}))
            \\
        ;
        const r = run(vm, src, .{ .deny_prefix = "/etc/" });
        const a_ok = if (std.Io.Dir.cwd().readFileAlloc(g_io, scratch ++ "/a.txt", g_gpa, .limited(100))) |d| std.mem.eql(u8, d, "data") else |_| false;
        check("3. fs.write 승인 둘, 거부 하나: 거부는 error.Denied", r.code == c.CL_SUCCESS and r.awaits == 3 and a_ok and std.mem.indexOf(u8, g_out.items, "error.Denied") != null and std.mem.endsWith(u8, g_out.items, "2\n"), "code={s} awaits={d} 출력={s}", .{ codeName(r.code), r.awaits, std.mem.trim(u8, g_out.items, "\n") });

        const r2 = run(vm,
            \\use fs
            \\fs.write('/tmp/tars-agent-s1/c.txt', 'data')!
            \\fs.write('/tmp/tars-agent-s1/d.txt', 'data')!
            \\print('not reached')
            \\
        , .{ .cancel_at = 1 });
        const d_missing = if (std.Io.Dir.cwd().access(g_io, scratch ++ "/d.txt", .{})) |_| false else |_| true;
        const r3 = run(vm, "print('still alive')\n", .{});
        check("3b. 두 번째 승인에서 취소: abandon, VM은 다음 스크립트를 받는다", r2.code == c.CL_ERROR_INTERRUPT and d_missing and r3.code == c.CL_SUCCESS, "취소 code={s} d.txt 없음={} 다음 eval={s}", .{ codeName(r2.code), d_missing, codeName(r3.code) });

        const r4 = run(vm,
            \\use proc
            \\out := proc.exec('echo hi; uname -s')!
            \\print(out.trim('\n'))
            \\
        , .{});
        check("3c. proc.exec: 승인 뒤 루프가 프로세스를 돌리고 stdout을 돌려준다", r4.code == c.CL_SUCCESS and r4.awaits == 1 and std.mem.startsWith(u8, g_out.items, "hi"), "code={s} 출력={s} | {s}", .{ codeName(r4.code), std.mem.trim(u8, g_out.items, "\n"), if (r4.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });

        // 버린 Future와 태그
        const r5 = run(vm,
            \\use fs
            \\_ = fs.write_async('/tmp/tars-agent-s1/dropped.txt', 'x')
            \\fs.write('/tmp/tars-agent-s1/e.txt', 'data')!
            \\
        , .{});
        const dropped_missing = if (std.Io.Dir.cwd().access(g_io, scratch ++ "/dropped.txt", .{})) |_| false else |_| true;
        check("3d. await하지 않고 버린 요청은 아무 일도 하지 않는다 (승인 우회 없음)", r5.code == c.CL_SUCCESS and dropped_missing and g_asked.items.len == 1 and g_asked.items[0] == 2, "code={s} 물은 요청 번호={any} dropped.txt 없음={}", .{ codeName(r5.code), g_asked.items, dropped_missing });

        // 스크립트가 직접 만든 Future
        const r6 = run(vm,
            \\r := FutureResolver.new(int)
            \\f := r.future()
            \\print(f.await())
            \\
        , .{});
        check("3e. 스크립트가 만든 미완료 Future(태그 0)는 버린다", (r6.code == c.CL_ERROR_INTERRUPT and g_abandoned_foreign) or r6.code == c.CL_ERROR_COMPILE, "code={s} foreign={} | {s}", .{ codeName(r6.code), g_abandoned_foreign, if (r6.code == c.CL_ERROR_COMPILE) firstLine(errorSummary(vm)) else "" });
        // 자는 fiber가 스크립트의 Future를 완료시킨다. 태그 0이라고 바로 버리면 맞는 스크립트가 끊긴다.
        const r6t = run(vm,
            \\use time
            \\fn finish(r FutureResolver[int]):
            \\    time.sleep(time.millis(20))
            \\    r.complete(7)
            \\fn show(f Future[int]):
            \\    print(f.await())
            \\rt := FutureResolver.new(int)
            \\scope |s|:
            \\    s.start(show, {rt.future()})
            \\    s.start(finish, {rt})
            \\
        , .{});
        check("3e2. 자는 fiber가 완료시킬 Future(태그 0)는 타이머까지 기다렸다 잇는다", r6t.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "7\n"), "code={s} 멈춤={d} 출력={s}", .{ codeName(r6t.code), r6t.awaits, std.mem.trim(u8, g_out.items, "\n") });
        // 완료되지 않을 Future와 끝없이 자는 fiber. 벽시계가 대기 중에 울려도 끊는다.
        const t6 = nowMs();
        const th6 = std.Thread.spawn(.{}, timerThread, .{ vm, 200 }) catch unreachable;
        const r6w = run(vm,
            \\use time
            \\fn naps():
            \\    while true:
            \\        time.sleep(time.millis(10))
            \\fn stuck(f Future[int]):
            \\    print(f.await())
            \\rw := FutureResolver.new(int)
            \\scope |s|:
            \\    s.start(stuck, {rw.future()})
            \\    s.start(naps, {})
            \\
        , .{});
        th6.join();
        const dt6 = nowMs() - t6;
        check("3e3. 타이머를 기다리는 중의 벽시계도 끊는다", r6w.code == c.CL_ERROR_INTERRUPT and dt6 >= 190 and dt6 < 2000, "code={s} {d}ms 뒤 (타이머 200ms) | {s}", .{ codeName(r6w.code), dt6, firstLine(errorSummary(vm)) });

        const live = c.cl_thread_count_objects(c.cl_vm_main_thread(vm));
        check("3f. 승인 흐름 뒤 살아 있는 객체 수", true, "live objects={d} (persist_main의 선언과 지역 변수가 남아 있을 수 있다)", .{live});
    }

    // 4. 동시 승인 (ADR 0016): scope 블록으로 요청 둘
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const r = run(vm,
            \\use fs
            \\fn w(path str) -> !void:
            \\    fs.write(path, 'x')!
            \\fn both() -> !void:
            \\    scope |s|:
            \\        s.start(w, {'/tmp/tars-agent-s1/s1.txt'})
            \\        s.start(w, {'/tmp/tars-agent-s1/s2.txt'})
            \\try:
            \\    both()!
            \\    print('both done')
            \\else |e|:
            \\    print('failed %{e}')
            \\
        , .{});
        check("4. scope 블록의 요청 둘: 번호 순으로 하나씩 묻는다", r.code == c.CL_SUCCESS and g_asked.items.len == 2 and g_asked.items[0] == 1 and g_asked.items[1] == 2 and std.mem.indexOf(u8, g_out.items, "both done") != null, "code={s} awaits={d} 물은 순서={any} 출력={s} | {s}", .{ codeName(r.code), r.awaits, g_asked.items, std.mem.trim(u8, g_out.items, "\n"), if (r.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });

        const r2 = run(vm,
            \\use fs
            \\fn w(path str) -> !void:
            \\    fs.write(path, 'x')!
            \\fn both() -> !void:
            \\    scope |s|:
            \\        s.start(w, {'/etc/tars-denied-1'})
            \\        s.start(w, {'/tmp/tars-agent-s1/s3.txt'})
            \\try:
            \\    both()!
            \\    print('both done')
            \\else |e|:
            \\    print('failed %{e}')
            \\
        , .{ .deny_prefix = "/etc/" });
        const s3_missing = if (std.Io.Dir.cwd().access(g_io, scratch ++ "/s3.txt", .{})) |_| false else |_| true;
        var undone: usize = 0;
        for (g_reqs.items) |q| {
            if (!q.done) undone += 1;
        }
        check("4b. 하나를 거부하면 나머지 요청은 묻지 않은 채 버려진다", r2.code == c.CL_SUCCESS and g_asked.items.len == 1 and s3_missing and undone == 1, "code={s} 물은 순서={any} s3.txt 없음={} 완료 안 된 요청={d} 출력={s}", .{ codeName(r2.code), g_asked.items, s3_missing, undone, std.mem.trim(u8, g_out.items, "\n") });

        const r3 = run(vm,
            \\use fs
            \\fn w(path str) -> !void:
            \\    fs.write(path, 'x')!
            \\fn inner() -> !void:
            \\    scope |s|:
            \\        s.start(w, {'/tmp/tars-agent-s1/n2.txt'})
            \\        s.start(w, {'/tmp/tars-agent-s1/n3.txt'})
            \\fn outer() -> !void:
            \\    scope |s|:
            \\        s.start(w, {'/tmp/tars-agent-s1/n1.txt'})
            \\        s.start(inner, {})
            \\try:
            \\    outer()!
            \\    print('nested done')
            \\else |e|:
            \\    print('failed %{e}')
            \\
        , .{});
        check("4c. 중첩 scope 블록: 번호 순 완료로 끝까지 간다", r3.code == c.CL_SUCCESS and std.mem.indexOf(u8, g_out.items, "nested done") != null and g_asked.items.len == 3, "code={s} awaits={d} 물은 순서={any} | {s}", .{ codeName(r3.code), r3.awaits, g_asked.items, if (r3.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });
    }

    // 5. 상한 넷
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        _ = run(vm, "keep := 7\nfn helper() -> int:\n    return 11\n", .{});

        c.cl_vm_set_fuel(vm, 100_000);
        var t0 = nowMs();
        const r = run(vm, "n := 0\nwhile true:\n    n += 1\n", .{});
        check("5a. 연료(fuel): 무한 루프가 INTERRUPT로 끝난다", r.code == c.CL_ERROR_INTERRUPT, "code={s} {d}ms | {s}", .{ codeName(r.code), nowMs() - t0, firstLine(errorSummary(vm)) });
        c.cl_vm_set_fuel(vm, 0);

        const th = try std.Thread.spawn(.{}, timerThread, .{ vm, 200 });
        t0 = nowMs();
        const r2 = run(vm, "m := 0\nwhile true:\n    m += 1\n", .{});
        th.join();
        check("5b. 벽시계(wall-clock): 타이머 스레드의 cl_vm_interrupt", r2.code == c.CL_ERROR_INTERRUPT, "code={s} {d}ms 뒤 (타이머 200ms)", .{ codeName(r2.code), nowMs() - t0 });

        // 세션이 싣는 time에 0.5.0부터 time.sleep이 있다. fuel을 쓰지 않고 잠들므로 벽시계가 멈춰야 한다.
        const th2 = try std.Thread.spawn(.{}, timerThread, .{ vm, 200 });
        t0 = nowMs();
        const r2s = run(vm, "use time\ntime.sleep(time.seconds(60))\n", .{});
        th2.join();
        const dt2 = nowMs() - t0;
        check("5b2. time.sleep(60초)도 벽시계 interrupt에 멈춘다", r2s.code == c.CL_ERROR_INTERRUPT and dt2 < 2000, "code={s} {d}ms 뒤 (타이머 200ms) | {s}", .{ codeName(r2s.code), dt2, if (r2s.code != c.CL_ERROR_INTERRUPT) firstLine(errorSummary(vm)) else "" });

        c.cl_vm_set_stack_limit(vm, 1 << 20);
        const r3 = run(vm, "fn rec(n int) -> int:\n    return rec(n + 1) + 1\nprint(rec(0))\n", .{});
        check("5c. 스택 상한: 폭주 재귀가 PANIC(Stack overflow)", r3.code == c.CL_ERROR_PANIC and std.mem.indexOf(u8, errorSummary(vm), "Stack overflow") != null, "code={s} | {s}", .{ codeName(r3.code), firstLine(errorSummary(vm)) });

        const before = c.cl_vm_memory_used(vm);
        c.cl_vm_set_memory_limit(vm, @intCast(before + 8 * 1024 * 1024));
        const r4 = run(vm, "xs := []int{}\nfor 0..1000000000 |i|:\n    xs += i\n", .{});
        const after = c.cl_vm_memory_used(vm);
        check("5d. 메모리 상한: 폭주 할당이 PANIC(OutOfMemory)", r4.code == c.CL_ERROR_PANIC and std.mem.indexOf(u8, errorSummary(vm), "OutOfMemory") != null, "code={s} VM 메모리 {d}KiB -> {d}KiB | {s}", .{ codeName(r4.code), before / 1024, after / 1024, firstLine(errorSummary(vm)) });
        c.cl_vm_set_memory_limit(vm, 0);

        const r5 = run(vm, "print(helper())\n", .{});
        const r6 = run(vm, "print(keep)\n", .{});
        check("5e. 상한에 걸린 뒤: 함수 선언은 남고 지역 변수는 사라진다", r5.code == c.CL_SUCCESS and r6.code == c.CL_ERROR_COMPILE, "helper()={s} keep={s} | {s}", .{ codeName(r5.code), codeName(r6.code), firstLine(errorSummary(vm)) });
    }

    // 6. persist_main과 validate
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const r1 = run(vm, "use fs\ncount := 3\nfn twice(n int) -> int:\n    return n * 2\n", .{});
        const r2 = run(vm, "count += 1\nprint(twice(count))\n", .{});
        check("6a. persist_main: 변수, 함수, use가 다음 eval로 이어진다", r1.code == c.CL_SUCCESS and r2.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "8\n"), "출력={s}", .{std.mem.trim(u8, g_out.items, "\n")});

        const bad = "total := count + 1\nprint(totl)\n";
        const vcode = c.cl_vm_validate(vm, B(bad));
        var ce: c.CLCompileError = undefined;
        const has = c.cl_vm_compile_error(vm, &ce);
        const sum = c.cl_vm_compile_error_summary(vm);
        check("6b. validate: 세션의 변수를 보면서 컴파일만 하고 구조화된 오류를 준다", vcode == c.CL_ERROR_COMPILE and has and ce.has_loc and ce.line == 1, "kind={d} line={d} col={d} len={d} msg={s}", .{ ce.kind, ce.line, ce.col, ce.len, S(ce.msg) });
        std.debug.print("       요약 문자열:\n{s}\n", .{S(sum)});
        c.cl_vm_freeb(vm, sum);

        const vok = c.cl_vm_validate(vm, B("fn only_validated() -> int:\n    return 1\nprobe := 5\n"));
        const r3 = run(vm, "print(only_validated())\n", .{});
        const r4 = run(vm, "print(count)\n", .{});
        check("6c. validate한 선언은 넘어가지 않고 세션은 그대로다", vok == c.CL_SUCCESS and r3.code == c.CL_ERROR_COMPILE and r4.code == c.CL_SUCCESS, "validate={s} 검증만 한 함수 호출={s} count={s}", .{ codeName(vok), codeName(r3.code), std.mem.trim(u8, g_out.items, "\n") });

        const vraw = c.cl_vm_validate(vm, B("p := Ptr[int](0)\n"));
        const sraw = if (vraw != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "";
        check("6d. validate가 raw 포인터를 거부하는가 (설정 인자가 없다)", true, "validate={s} | {s}", .{ codeName(vraw), sraw });

        const t0 = nowMs();
        var i: usize = 0;
        while (i < 200) : (i += 1) _ = c.cl_vm_validate(vm, B("x := count * 2\nprint(twice(x))\n"));
        const tv = nowMs() - t0;
        const t1 = nowMs();
        i = 0;
        while (i < 200) : (i += 1) _ = run(vm, "print(twice(count))\n", .{});
        check("6e. 비용: validate와 eval 각 200회", true, "validate {d}ms, eval {d}ms (200회 합)", .{ tv, nowMs() - t1 });
    }

    // 6f~6h. 실패한 컴파일 뒤에도 같은 VM이 계속 된다. 에이전트에서 컴파일 실패는 정상 경로다.
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const v1 = c.cl_vm_validate(vm, B("names := []str{'a', 'b'}\ncounts := Map[str, int]{}\nnames.sort(|a, b| counts[a] > counts[b])\n"));
        const msg1 = firstLine(errorSummary(vm));
        const v2 = c.cl_vm_validate(vm, B("counts := Map[str, int]{}\ncounts['a'] = 1\nprint(counts['a'])\n"));
        const r2 = run(vm, "counts := Map[str, int]{}\ncounts['a'] = 1\nprint(counts['a'])\n", .{});
        check("6f. 검증 실패 뒤 같은 VM의 다음 검증과 실행", v1 == c.CL_ERROR_COMPILE and v2 == c.CL_SUCCESS and r2.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "1\n"), "첫 검증={s} ({s}) 다음 검증={s} 실행={s} 출력={s}", .{ codeName(v1), msg1, codeName(v2), codeName(r2.code), std.mem.trim(u8, g_out.items, "\n") });

        const vm2 = c.cl_vm_init() orelse @panic("cl_vm_init: out of memory");
        defer c.cl_vm_deinit(vm2);
        c.cl_vm_set_loader(vm2, flakyLoader);
        c.cl_vm_set_printer(vm2, printer);
        g_flaky_calls = 0;
        const f1 = run(vm2, "use flaky\nprint(flaky.get())\n", .{});
        const f2 = run(vm2, "print('plain')\n", .{});
        const f3 = run(vm2, "use flaky\nprint(flaky.get())\n", .{});
        check("6g. 모듈 소스가 컴파일에 실패한 뒤 다음 use에서 다시 불러온다", f1.code == c.CL_ERROR_COMPILE and f2.code == c.CL_SUCCESS and f3.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "7\n") and g_flaky_calls == 2, "첫 use={s} 그다음={s} 다시 use={s} 출력={s} 로더 호출={d}", .{ codeName(f1.code), codeName(f2.code), codeName(f3.code), std.mem.trim(u8, g_out.items, "\n"), g_flaky_calls });

        const v3 = c.cl_vm_validate(vm, B("out := ^[]str{}\nout += 'x'\n"));
        const msg3 = firstLine(errorSummary(vm));
        const r3 = run(vm, "out := ^[]str{}\nout.* += 'x'\nout.* += 'y'\nprint(out.len())\n", .{});
        check("6h. 목록 참조에 +=는 검증이 잡고, out.* +=는 붙인다", v3 == c.CL_ERROR_COMPILE and r3.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "2\n"), "검증={s} ({s}) out.* += 실행={s} 출력={s}", .{ codeName(v3), msg3, codeName(r3.code), std.mem.trim(u8, g_out.items, "\n") });
    }

    // 6i~6l. 세션이 남는 경우와 사라지는 경우, 호스트가 그것을 아는 길(cl_vm_reset_pending)
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        _ = run(vm, "use proc\nkeep := 7\n", .{});
        const v1 = c.cl_vm_validate(vm, B("s := \"a\\|b\"\n"));
        var ce: c.CLCompileError = undefined;
        const has = c.cl_vm_compile_error(vm, &ce);
        const msg1 = firstLine(errorSummary(vm));
        const pend1 = c.cl_vm_reset_pending(vm);
        const r1 = run(vm, "x := '\\xZZ'\n", .{});
        const pend2 = c.cl_vm_reset_pending(vm);
        const r2 = run(vm, "print(keep)\nprint(proc.exec('echo p')!.trim())\n", .{});
        const msg2 = if (r2.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "";
        check("6i. 이스케이프 오류는 위치 있는 컴파일 오류이고 세션이 남는다", v1 == c.CL_ERROR_COMPILE and has and ce.has_loc and r1.code == c.CL_ERROR_COMPILE and !pend1 and !pend2 and r2.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "7\np\n"), "검증={s} line={d} col={d} reset_pending={} \\xZZ eval={s} reset_pending={} 다음 실행={s} 출력={s} | {s} | {s}", .{ codeName(v1), ce.line, ce.col, pend1, codeName(r1.code), pend2, codeName(r2.code), std.mem.trim(u8, g_out.items, "\n"), msg1, msg2 });

        const r3 = run(vm, "z := 'a\\0b'\nprint(z.len())\nprint(z[1].fmt(.dec))\n", .{}); // 0.5.0부터 print(byte)는 글자를 찍는다
        check("6j. '\\0'은 NUL(0x00)이다", r3.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "3\n0\n"), "code={s} 출력={s}", .{ codeName(r3.code), std.mem.trim(u8, g_out.items, "\n") });

        // panic: reset이 아니다. main 지역은 모두 버려지고 함수와 use는 남는다 (cyber 문서의 세션 절)
        _ = run(vm, "fn helper() -> int:\n    return 11\n", .{});
        const r4 = run(vm, "fresh := 1\nxs := []int{1}\nprint(xs[5])\n", .{});
        const pend4 = c.cl_vm_reset_pending(vm);
        const r5 = run(vm, "print(helper())\nprint(proc.exec('echo q')!.trim())\n", .{});
        const out5 = g_gpa.dupe(u8, std.mem.trim(u8, g_out.items, "\n")) catch "";
        const r6 = run(vm, "print(keep)\n", .{});
        check("6k. panic 뒤: 함수와 use는 남고 앞선 eval의 지역도 사라진다, reset_pending은 false (관찰)", r4.code == c.CL_ERROR_PANIC and !pend4 and r5.code == c.CL_SUCCESS and r6.code == c.CL_ERROR_COMPILE, "panic eval={s} reset_pending={} helper와 proc={s} ({s}) keep={s} | {s}", .{ codeName(r4.code), pend4, codeName(r5.code), out5, codeName(r6.code), firstLine(errorSummary(vm)) });
    }
    {
        // VM의 첫 컴파일이 실패하면 다음 eval은 reset된 VM에서 시작하고, 호스트는 그것을 묻는다
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const r1 = run(vm, "print(nope)\n", .{});
        const pend1 = c.cl_vm_reset_pending(vm);
        const r2 = run(vm, "use fs\nkeep := 1\n", .{});
        const pend2 = c.cl_vm_reset_pending(vm);
        const r3 = run(vm, "print(keep)\n", .{});
        check("6l. 첫 컴파일 실패 뒤 reset_pending이 true, 다음 eval부터 세션이 이어진다", r1.code == c.CL_ERROR_COMPILE and pend1 and r2.code == c.CL_SUCCESS and !pend2 and r3.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "1\n"), "첫 eval={s} reset_pending={} 다음={s} reset_pending={} keep={s}", .{ codeName(r1.code), pend1, codeName(r2.code), pend2, std.mem.trim(u8, g_out.items, "\n") });
    }

    // 6m. 호스트 함수를 값으로 부르는 경로에서도 매개변수를 반환 슬롯보다 먼저 읽어도 된다
    {
        var got: std.ArrayList(u8) = .empty;
        defer got.deinit(g_gpa);
        var all = true;
        for (order_forms) |f| {
            const vm = c.cl_vm_init() orelse @panic("cl_vm_init: out of memory");
            defer c.cl_vm_deinit(vm);
            c.cl_vm_set_loader(vm, orderLoader);
            c.cl_vm_set_printer(vm, printer);
            const r = run(vm, f.src, .{});
            const out = std.mem.trim(u8, g_out.items, "\n");
            const ok = r.code == c.CL_SUCCESS and std.mem.eql(u8, out, f.want);
            all = all and ok;
            got.print(g_gpa, "{s}={s} ", .{ f.name, if (ok) out else codeName(r.code) }) catch {};
        }
        check("6m. 매개변수를 먼저 읽는 호스트 함수: 직접, 함수 포인터 값, 함수 union 값, sort가 부르는 함수", all, "{s}", .{got.items});
    }

    // 6m2. str 매개변수는 호출한 쪽이 빌려 주고 놓는다: 힙 문자열로 불러도 두 번 놓거나 새지 않는다
    {
        const vm = c.cl_vm_init() orelse @panic("cl_vm_init: out of memory");
        defer c.cl_vm_deinit(vm);
        c.cl_vm_set_loader(vm, orderLoader);
        c.cl_vm_set_printer(vm, printer);
        const main_t = c.cl_vm_main_thread(vm);
        const r0 = run(vm, heap_str_defs, .{});
        var ok = r0.code == c.CL_SUCCESS;
        var first_live: usize = 0;
        var live: usize = 0;
        for (0..10) |n| {
            const r = run(vm, heap_str_call, .{});
            ok = ok and r.code == c.CL_SUCCESS and std.mem.eql(u8, std.mem.trim(u8, g_out.items, "\n"), heap_str_want);
            live = c.cl_thread_count_objects(main_t);
            if (n == 0) first_live = live;
        }
        check("6m2. 힙 문자열을 str 매개변수로: read, write, exec, first, less", ok and live == first_live, "정의={s} 출력={s} live objects 1회 뒤={d} 10회 뒤={d}", .{ codeName(r0.code), std.mem.trim(u8, g_out.items, "\n"), first_live, live });
    }

    // 6n. 오류 복구(0.4.15 재릴리스): 세션 VM의 검증이 오류를 모두 돌려주는가.
    // 구문 오류는 모두, 구문 오류가 없으면 본문(main, 함수)마다 하나. 세션은 그대로 이어진다.
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        const r0 = run(vm, "keep := 7\n", .{});
        const syn = "a := )\nprint(1)\nb := (3\nc := 4\nif c > 1\n    print(c)\n";
        const typ = "fn f() -> int:\n    return true\nfn g() int:\n    return 1\nfn h() -> str:\n    return totl\nprint(nope)\n";
        const typ2 = "fn f() -> int:\n    return true\nfn h() -> str:\n    return totl\nprint(nope)\n";
        _ = c.cl_vm_validate(vm, B(syn));
        const n_off = c.cl_vm_compile_report_count(vm);
        c.cl_vm_set_error_recovery(vm, true);
        const vs = c.cl_vm_validate(vm, B(syn));
        const n_syn = c.cl_vm_compile_report_count(vm);
        var lines: [256]u8 = undefined;
        var ll: usize = 0;
        var k: usize = 0;
        while (k < n_syn) : (k += 1) {
            var rep: c.CLReport = undefined;
            if (!c.cl_vm_compile_report(vm, k, &rep)) break;
            const w = std.fmt.bufPrint(lines[ll..], "{d}:{d} ", .{ rep.line + 1, rep.col + 1 }) catch break;
            ll += w.len;
        }
        _ = c.cl_vm_validate(vm, B(typ));
        const n_typ_decl = c.cl_vm_compile_report_count(vm);
        const vt = c.cl_vm_validate(vm, B(typ2));
        const n_typ = c.cl_vm_compile_report_count(vm);
        var msgs: [512]u8 = undefined;
        var ml: usize = 0;
        k = 0;
        while (k < n_typ) : (k += 1) {
            var rep: c.CLReport = undefined;
            if (!c.cl_vm_compile_report(vm, k, &rep)) break;
            const w = std.fmt.bufPrint(msgs[ml..], "[{d}] {s} ", .{ rep.line + 1, firstLine(S(rep.msg)) }) catch break;
            ml += w.len;
        }
        const r1 = run(vm, "print(keep)\n", .{});
        const out1 = std.mem.trim(u8, g_out.items, "\n");
        const ok = r0.code == c.CL_SUCCESS and n_off == 1 and vs == c.CL_ERROR_COMPILE and n_syn >= 3 and vt == c.CL_ERROR_COMPILE and n_typ == 3 and r1.code == c.CL_SUCCESS and std.mem.eql(u8, out1, "7");
        check("6n. 오류 복구: 검증이 구문 오류를 모두, 본문마다 오류 하나를 돌려주고 세션은 이어진다", ok, "끔={d} 구문={d}({s}) 선언 오류 섞임={d} 본문 셋={d} 세션 keep={s} | {s}", .{ n_off, n_syn, lines[0..ll], n_typ_decl, n_typ, out1, msgs[0..ml] });
    }

    // 6o. 0.4.16 임베딩: CLReport의 고칠 편집, 한 본문의 오류 여럿, 매개변수 이름 힌트, 실패한 컴파일의 힌트.
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        c.cl_vm_set_symbol_info(vm, true);
        // (1) 컴파일러가 아는 편집을 소스에 적용하면 검증이 통과한다.
        const src = "xs := []int{1}\nxs = xs.append(2)\nprint(xs.len())\n";
        const v1 = c.cl_vm_validate(vm, B(src));
        var rep: c.CLReport = undefined;
        const got = c.cl_vm_compile_report(vm, 0, &rep);
        var fixed: [256]u8 = undefined;
        var fl: usize = 0;
        var v1b: ?c.CLResultCode = null;
        var ftb: [64]u8 = undefined;
        var ftl: usize = 0;
        if (got and rep.has_fix and rep.fix_end_pos <= src.len) {
            const ft = S(rep.fix_text);
            ftl = @min(ft.len, ftb.len);
            @memcpy(ftb[0..ftl], ft[0..ftl]);
            const parts = [_][]const u8{ src[0..rep.fix_pos], ft, src[rep.fix_end_pos..] };
            for (parts) |p| {
                @memcpy(fixed[fl..][0..p.len], p);
                fl += p.len;
            }
            v1b = c.cl_vm_validate(vm, B(fixed[0..fl]));
        }
        // (2) 한 함수 본문의 오류 둘.
        c.cl_vm_set_error_recovery(vm, true);
        const v2 = c.cl_vm_validate(vm, B("fn f():\n    print(a1)\n    print(a2)\nf()\n"));
        const n2 = c.cl_vm_compile_report_count(vm);
        // (3) 호출 자리의 매개변수 이름 힌트.
        _ = c.cl_vm_validate(vm, B("fn add(a int, b int) -> int:\n    return a + b\nprint(add(1, 2))\n"));
        var hs: [*c]const c.CLHint = null;
        const nh3 = c.cl_vm_symbol_hints(vm, &hs);
        var n_param: usize = 0;
        var i: usize = 0;
        while (i < nh3) : (i += 1) {
            if (hs[i].kind == c.CL_HINT_PARAM_NAME) n_param += 1;
        }
        // (4) 실패한 컴파일에서도 힌트가 나온다.
        _ = c.cl_vm_validate(vm, B("n := 3\nm := n + 1\nprint(missing)\n"));
        const nh4 = c.cl_vm_symbol_hints(vm, &hs);
        const ok = v1 == c.CL_ERROR_COMPILE and got and rep.has_fix and v1b != null and v1b.? == c.CL_SUCCESS and v2 == c.CL_ERROR_COMPILE and n2 == 2 and n_param == 2 and nh4 > 0;
        check("6o. 0.4.16 임베딩: 고칠 편집을 적용하면 통과, 한 본문의 오류 둘, 매개변수 이름 힌트, 실패 뒤 힌트", ok, "fix={} 편집 '{s}' 적용 뒤={s} | 본문 오류={d} | 매개변수 힌트={d} | 실패 뒤 힌트={d}", .{ got and rep.has_fix, ftb[0..ftl], if (v1b) |x| codeName(x) else "-", n2, n_param, nh4 });
    }

    // 7. 샌드박스 경계
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        g_denied_modules = 0;
        const r1 = run(vm, "use io\nprint(1)\n", .{});
        const s1 = firstLine(errorSummary(vm));
        check("7a. use io: 허용 목록 밖이라 호스트 로더가 거부한다", r1.code == c.CL_ERROR_COMPILE and g_denied_modules == 1, "code={s} | {s}", .{ codeName(r1.code), s1 });
        const r1m = run(vm, "use math\nuse toon\nprint(math.sqrt(16.0))\n", .{});
        check("7a2. use math, use toon: 의존 모듈(c, meta, json)을 거쳐 실린다", r1m.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "4.0\n"), "code={s} 출력={s} | {s}", .{ codeName(r1m.code), g_out.items, firstLine(errorSummary(vm)) });
        const r1p = run(vm, "use path\nprint(path.join('a', 'b/c.txt'))\nprint(path.dir('a'))\n", .{});
        check("7a3. use path: 파일 시스템을 보지 않는 경로 함수가 실린다 (ADR 0027)", r1p.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "a/b/c.txt\n.\n"), "code={s} 출력={s} | {s}", .{ codeName(r1p.code), std.mem.trim(u8, g_out.items, "\n"), firstLine(errorSummary(vm)) });
        // test는 성공한 검사 뒤 출력이 이어지고, 실패한 검사는 panic이다 (ADR 0028).
        const r1t = run(vm, "use test\ntest.eq(3, 1 + 2)\ntest.eq_slice([]int{1, 2}, {1, 2})\nprint('ok')\n", .{});
        const out_t = std.mem.trim(u8, g_out.items, "\n");
        const ok_t = r1t.code == c.CL_SUCCESS and std.mem.eql(u8, out_t, "ok");
        const r1f = run(vm, "use test\ntest.eq(3, 1 + 1)\n", .{});
        const msg_f = firstLine(errorSummary(vm));
        check("7a4. use test: 검사 함수가 실리고 실패는 panic이다 (ADR 0028)", ok_t and r1f.code == c.CL_ERROR_PANIC, "성공={s} 출력={s} 실패={s} | {s}", .{ codeName(r1t.code), out_t, codeName(r1f.code), msg_f });
        // random은 의존 math를 거쳐 실린다. 같은 시드는 모듈 함수와 Rng가 같은 수를 낸다. 보안 함수는 OS 엔트로피를 읽는다 (ADR 0032).
        const r1r = run(vm, "use random\nrandom.seed(42)\na := random.int(1..=6)\nr := random.Rng(42)\nprint(a == r.int(1..=6))\nprint(random.token_hex(8).len())\n", .{});
        check("7a5. use random: 시드 재현과 보안 난수가 실린다 (ADR 0032)", r1r.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "true\n16\n"), "code={s} 출력={s} | {s}", .{ codeName(r1r.code), std.mem.trim(u8, g_out.items, "\n"), firstLine(errorSummary(vm)) });
        // numeric은 네이티브 커널로 계산한다. 메모리 상한과 연료가 커널에도 들어야 연다 (ADR 0034).
        const r1n = run(vm, "use numeric\nm := numeric.from_rows({{'1', '2'}, {'3', ''}}, {blank: 0.0})!\nprint(m.mean({axis: 0}))\nprint(m.matmul(m.t()).sum())\n", .{});
        const ok_n = r1n.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "[2.0  1.0]\n20.0\n");
        const r1o = run(vm, "print(m.col(0).equal(numeric.vector({1, 3})))\n", .{});
        const ok_o = r1o.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "true\n");
        check("7a6. use numeric: 표에서 행렬을 만들어 계산하고, 배열이 다음 eval에 남는다 (ADR 0034)", ok_n and ok_o, "code={s}, {s} | {s}", .{ codeName(r1n.code), codeName(r1o.code), firstLine(errorSummary(vm)) });
        c.cl_vm_set_memory_limit(vm, @intCast(c.cl_vm_memory_used(vm) + 64 * 1024 * 1024));
        const r1b = run(vm, "print(numeric.zeros(100000, 100000).sum())\n", .{});
        const oom_n = r1b.code == c.CL_ERROR_PANIC and std.mem.indexOf(u8, errorSummary(vm), "OutOfMemory") != null;
        const msg_b = codeName(r1b.code);
        c.cl_vm_set_memory_limit(vm, 0);
        const t_n = nowMs();
        c.cl_vm_set_fuel(vm, 10_000);
        const r1k = run(vm, "print(numeric.ones(3000, 3000).matmul(numeric.ones(3000, 3000)).sum())\n", .{});
        const ms_n = nowMs() - t_n;
        c.cl_vm_set_fuel(vm, 0);
        // 원소가 없는 배열의 긴 차원은 메모리에 묶이지 않는다. 0.5.17 뒤 `60292ebf`는 여기서 끝나지 않았다 (cyber N-285).
        const r1z = run(vm, "e := numeric.zeros(int.max, 0)\nprint((e + 1).equal(e.copy()))\n", .{});
        const ok_z = r1z.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "true\n");
        const r1l = run(vm, "print(numeric.ones(3).sum())\n", .{});
        check("7a7. numeric의 커널도 상한을 받는다: 80 GB 배열은 OutOfMemory, 큰 matmul은 연료로 멈추고, 빈 배열의 긴 차원을 돌지 않고, VM은 산다", oom_n and ok_z and r1k.code == c.CL_ERROR_INTERRUPT and r1l.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "3.0\n"), "메모리={s}, 연료={s} {d}ms, 빈 배열={}, 다음 eval={s}", .{ msg_b, codeName(r1k.code), ms_n, ok_z, codeName(r1l.code) });
        const r2 = run(vm, "use os\nprint(os.cwd())\n", .{});
        check("7b. use os: 라이브러리에 없는 모듈", r2.code == c.CL_ERROR_COMPILE, "code={s} | {s}", .{ codeName(r2.code), firstLine(errorSummary(vm)) });
        const r3 = run(vm, "p := Ptr[int](0)\nprint(p.*)\n", .{});
        check("7c. deny_raw_ptrs: 스크립트의 raw 포인터는 컴파일 오류", r3.code == c.CL_ERROR_COMPILE, "code={s} | {s}", .{ codeName(r3.code), firstLine(errorSummary(vm)) });
        // 컴파일 타임에 평가되는 본문. 0.5.10까지는 검사를 건너뛰어 검증만으로 호스트 프로세스가 세그폴트했다 (cyber 0.5.11에서 고침).
        const v3c = c.cl_vm_validate(vm, B("fn peek() -> int:\n    return (as[Ptr[int]] 4096).*\nconst PEEK = peek()\nprint(PEEK)\n"));
        check("7c2. deny_raw_ptrs: 컴파일 타임 본문의 raw 포인터도 컴파일 오류", v3c == c.CL_ERROR_COMPILE, "검증={s} | {s}", .{ codeName(v3c), firstLine(errorSummary(vm)) });
        const r4 = run(vm, "use fs\nprint(fs.read('/tmp/tars-agent-s1/in.txt')!.len())\n", .{});
        check("7d. deny_raw_ptrs와 호스트 모듈 선언이 함께 동작한다", r4.code == c.CL_SUCCESS, "code={s} 출력={s} | {s}", .{ codeName(r4.code), std.mem.trim(u8, g_out.items, "\n"), if (r4.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });
        const r5 = run(vm, "x := @bitCast(int, 1.5)\nprint(x)\n", .{});
        check("7e. intrinsic(@bitCast)은 스크립트에서 못 쓴다", r5.code == c.CL_ERROR_COMPILE, "code={s} | {s}", .{ codeName(r5.code), firstLine(errorSummary(vm)) });
        const r6 = run(vm,
            \\fn work(n int) -> int:
            \\    return n * 2
            \\f := spawn work(21)
            \\print(f.await())
            \\
        , .{});
        const msg6 = firstLine(errorSummary(vm));
        const v6 = c.cl_vm_validate(vm, B("fn work(n int) -> int:\n    return n * 2\nf := spawn work(21)\n"));
        const vm_fresh = newVm();
        defer c.cl_vm_deinit(vm_fresh);
        const v6b = c.cl_vm_validate(vm_fresh, B("fn work(n int) -> int:\n    return n * 2\nf := spawn work(21)\n"));
        check("7f. deny_spawn: eval과 검증에서 spawn은 컴파일 오류", r6.code == c.CL_ERROR_COMPILE and v6 == c.CL_ERROR_COMPILE, "eval={s} 검증={s} (eval 전의 새 VM에서 검증={s}) | {s}", .{ codeName(r6.code), codeName(v6), codeName(v6b), msg6 });
        const r6s = run(vm, "fn work2(n int) -> int:\n    return n * 2\nscope |s|:\n    f := s.spawn(work2, {21})\n    print(f.await())\n", .{});
        check("7f2. deny_spawn: scope 블록의 s.spawn도 컴파일 오류 (cyber 0.5.13)", r6s.code == c.CL_ERROR_COMPILE and std.mem.indexOf(u8, errorSummary(vm), "deny_spawn") != null, "code={s} | {s}", .{ codeName(r6s.code), firstLine(errorSummary(vm)) });
        const r7 = run(vm, "use io\nprint(1)\n", .{});
        check("7g. use io: 기본 로더가 주는 모듈 (관찰)", true, "code={s} | {s}", .{ codeName(r7.code), if (r7.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "로드됨" });
        // c가 실리지 않은 VM에서 extern 선언. 0.4.13 릴리스는 검증 중에 세그폴트였다 (cyber 23ac9045에서 고침).
        const vm_x = newVm();
        defer c.cl_vm_deinit(vm_x);
        const ext = "#[extern='abs'] fn c_abs(a int) -> int\nprint(c_abs(-3))\n";
        const vx = c.cl_vm_validate(vm_x, B(ext));
        const rx = run(vm_x, ext, .{});
        const mx = firstLine(errorSummary(vm_x));
        const rx2 = run(vm_x, "print(2)\n", .{});
        check("7h. c 없이 #[extern]: 검증과 eval이 컴파일 오류, 세션은 이어진다", vx == c.CL_ERROR_COMPILE and rx.code == c.CL_ERROR_COMPILE and rx2.code == c.CL_SUCCESS, "검증={s} eval={s} 다음={s} | {s}", .{ codeName(vx), codeName(rx.code), codeName(rx2.code), mx });
        // c가 실린 VM(use math)에서 extern 선언과 use c. 0.4.22까지는 use c 없이 호스트 심볼을 부를 수 있었다 (cyber 0.5.0의 deny_ffi).
        const rf1 = run(vm_x, "use math\n#[extern] fn getpid() -> i32\nprint(getpid())\n", .{});
        const mf1 = firstLine(errorSummary(vm_x));
        const rf2 = run(vm_x, "use c\nprint(1)\n", .{});
        const mf2 = firstLine(errorSummary(vm_x));
        const rf3 = run(vm_x, "use math\nprint(math.sqrt(9.0))\n", .{});
        check("7h2. deny_ffi: c가 실려도 #[extern]과 use c는 컴파일 오류, math는 된다", rf1.code == c.CL_ERROR_COMPILE and rf2.code == c.CL_ERROR_COMPILE and rf3.code == c.CL_SUCCESS and std.mem.eql(u8, g_out.items, "3.0\n"), "extern={s} use c={s} math={s} | {s} | {s}", .{ codeName(rf1.code), codeName(rf2.code), codeName(rf3.code), mf1, mf2 });
        // 앞에 성공한 eval이 있는 세션에서 특수화가 실패한 뒤(`[]Array[int]`). 0.4.16, 0.4.17은 다음 검증이 세그폴트였다 (0.4.18에서 고침).
        const vm_n = newVm();
        defer c.cl_vm_deinit(vm_n);
        _ = run(vm_n, "use fs\n", .{});
        const nsrc = "xs := []Array[int]{}\n";
        const vn1 = c.cl_vm_validate(vm_n, B(nsrc));
        const mn = firstLine(errorSummary(vm_n));
        const vn2 = c.cl_vm_validate(vm_n, B("print(1)\n"));
        const rn2 = run(vm_n, "print(1)\n", .{});
        const out_n2 = std.mem.eql(u8, std.mem.trim(u8, g_out.items, "\n"), "1");
        const rn3 = run(vm_n, nsrc, .{});
        const rn4 = run(vm_n, "ys := Array[Array[int]]{Array[int]{1}}\nprint(ys.len())\n", .{});
        const out_n4 = std.mem.eql(u8, std.mem.trim(u8, g_out.items, "\n"), "1");
        check("7j. 특수화가 실패한 검증과 eval 뒤에도 세션이 다음 검증과 eval을 받는다 (0.4.18)", vn1 == c.CL_ERROR_COMPILE and vn2 == c.CL_SUCCESS and rn2.code == c.CL_SUCCESS and out_n2 and rn3.code == c.CL_ERROR_COMPILE and rn4.code == c.CL_SUCCESS and out_n4, "검증={s} 다음 검증={s} eval={s} 실패 eval={s} Array[Array]={s} | {s}", .{ codeName(vn1), codeName(vn2), codeName(rn2.code), codeName(rn3.code), codeName(rn4.code), mn });
        // 안내가 가르치는 `fn main():`만 둔 스크립트 뒤의 세션. 0.5.17 뒤 `5ec41316`까지는 main 없는 입력이 모두 거절됐다 (cyber N-286).
        const vm_m = newVm();
        defer c.cl_vm_deinit(vm_m);
        _ = run(vm_m, "kept := 7\n", .{});
        const m1 = run(vm_m, "fn main():\n    print('in main')\n", .{});
        const out_m1 = std.mem.eql(u8, g_out.items, "in main\n");
        const m2 = run(vm_m, "print('after %{kept}')\n", .{});
        const out_m2 = std.mem.eql(u8, g_out.items, "after 7\n");
        const m3 = run(vm_m, "fn main():\n    print('second')\n", .{});
        const out_m3 = std.mem.eql(u8, g_out.items, "second\n");
        const m4 = run(vm_m, "print('again')\n", .{});
        const out_m4 = std.mem.eql(u8, g_out.items, "again\n");
        check("7k. fn main() 스크립트 뒤에도 main 없는 스크립트가 돌고, 앞 지역이 남고, main은 저절로 다시 돌지 않는다", m1.code == c.CL_SUCCESS and out_m1 and m2.code == c.CL_SUCCESS and out_m2 and m3.code == c.CL_SUCCESS and out_m3 and m4.code == c.CL_SUCCESS and out_m4, "{s}, {s}, {s}, {s} | {s}", .{ codeName(m1.code), codeName(m2.code), codeName(m3.code), codeName(m4.code), firstLine(errorSummary(vm_m)) });
        // 값을 돌려주는 main의 결과. 앞 입력의 지역이 있으면 그 지역의 값이 결과로 나왔고 str은 호스트를 죽일 수 있었다 (cyber N-287).
        var res_m: c.CLEvalResult = undefined;
        const m5 = c.cl_vm_evalx(vm_m, B("main"), B("fn main() -> str:\n    return 'made' + ' here'\n"), evalConfig(), &res_m);
        var desc_m: []const u8 = "";
        if (m5 == c.CL_SUCCESS and res_m.res != null) {
            const d = c.cl_value_desc(vm_m, res_m.res_t, res_m.res);
            desc_m = g_gpa.dupe(u8, S(d)) catch "";
            c.cl_vm_freeb(vm_m, d);
        }
        check("7k2. 지역이 있는 세션에서 fn main() -> str의 결과는 main이 돌려준 값이다", m5 == c.CL_SUCCESS and std.mem.indexOf(u8, desc_m, "made here") != null, "code={s} 결과값={s}", .{ codeName(m5), desc_m });
        // 0.4.15의 cl_vm_symbol_hints: 검증 뒤 쓰지 않는 지역과 use를 호스트가 받을 수 있는가.
        // 세션의 최상위 지역은 다음 eval이 쓸 수 있으니 함수 안 지역과 따로 본다.
        const vm_h = newVm();
        defer c.cl_vm_deinit(vm_h);
        c.cl_vm_set_symbol_info(vm_h, true);
        const hsrc = "use math\nfn f() -> int:\n    unused := 3\n    _keep := 4\n    return 1\ntop := f()\n";
        const vh = c.cl_vm_validate(vm_h, B(hsrc));
        var hints: [*c]const c.CLHint = null;
        const nh = c.cl_vm_symbol_hints(vm_h, &hints);
        var hbuf: [512]u8 = undefined;
        var hlen: usize = 0;
        var unused_local = false;
        var unused_use = false;
        var unused_top = false;
        var i: usize = 0;
        while (i < nh) : (i += 1) {
            const h = hints[i];
            const d = S(h.detail);
            const kname = switch (h.kind) {
                c.CL_HINT_LOCAL_TYPE => "type",
                c.CL_HINT_SCOPE_EXIT => "scope",
                c.CL_HINT_UNUSED_LOCAL => "unused",
                c.CL_HINT_UNUSED_USE => "unused_use",
                c.CL_HINT_PARAM_NAME => "param",
                else => "?",
            };
            if (h.kind == c.CL_HINT_UNUSED_LOCAL and std.mem.eql(u8, d, "unused")) unused_local = true;
            if (h.kind == c.CL_HINT_UNUSED_LOCAL and std.mem.eql(u8, d, "top")) unused_top = true;
            if (h.kind == c.CL_HINT_UNUSED_USE and std.mem.eql(u8, d, "math")) unused_use = true;
            const w = std.fmt.bufPrint(hbuf[hlen..], "{s}:{s}@{d} ", .{ kname, d, h.pos }) catch break;
            hlen += w.len;
        }
        // 실패한 검증 뒤에는 쓰지 않는 이름을 내지 않는다.
        _ = c.cl_vm_validate(vm_h, B("fn g():\n    nope := 1\n    print(missing)\n"));
        var hints2: [*c]const c.CLHint = null;
        const nh2 = c.cl_vm_symbol_hints(vm_h, &hints2);
        var unused_after_fail: usize = 0;
        i = 0;
        while (i < nh2) : (i += 1) {
            if (hints2[i].kind == c.CL_HINT_UNUSED_LOCAL) unused_after_fail += 1;
        }
        check("7i. cl_vm_symbol_hints: 검증 뒤 쓰지 않는 지역과 use, 실패한 검증 뒤에는 없음 (0.4.15)", vh == c.CL_SUCCESS and unused_local and unused_use and unused_after_fail == 0, "검증={s} 힌트={d} 최상위 지역도 unused={} 실패 뒤 unused={d} | {s}", .{ codeName(vh), nh, unused_top, unused_after_fail, hbuf[0..hlen] });
    }

    // 8. #[bind]의 기본값 매개변수
    {
        const vm = newVm();
        defer c.cl_vm_deinit(vm);
        g_fs_default_param = true;
        const r = run(vm, "use fs\nprint(fs.peek('a'))\nprint(fs.peek('a', 5))\n", .{});
        g_fs_default_param = false;
        check("8. #[bind] 함수의 기본값 매개변수 (관찰)", true, "code={s} 출력={s} | {s}", .{ codeName(r.code), std.mem.trim(u8, g_out.items, "\n"), if (r.code != c.CL_SUCCESS) firstLine(errorSummary(vm)) else "" });
    }

    // 9. VM 비용
    {
        const t0 = nowMs();
        var vms: [20]?*c.CLVM = undefined;
        for (&vms) |*v| {
            v.* = newVm();
            _ = run(v.*, "use fs\nprint(1)\n", .{});
        }
        const dt = nowMs() - t0;
        const mem = c.cl_vm_memory_used(vms[0]);
        for (vms) |v| c.cl_vm_deinit(v);
        check("9. VM 20개 생성과 첫 eval", true, "{d}ms (개당 {d}ms), VM 하나가 쥔 메모리 {d}KiB", .{ dt, @divTrunc(dt, 20), mem / 1024 });
    }

    std.debug.print("\n합계: PASS {d}, FAIL {d}\n", .{ g_pass, g_fail });
    std.process.exit(if (g_fail == 0) 0 else 1);
}
