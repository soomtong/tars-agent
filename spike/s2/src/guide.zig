// 모델에게 주는 Cyber 안내 (ADR 0033). 정본은 cyber 패키지의 docs/agent-guide.md다.
// 나누는 법은 cyber의 스킬(`cyber doc --skill`)과 같다: 머리말과 두 절은 시스템 프롬프트에 싣고(body),
// 나머지 절은 주제로 나눠 스크립트의 help(name)이 준다. 모듈 이름을 주면 docs/api.json에서 시그니처를 준다.
const std = @import("std");

const guide_md = @embedFile("cyber_guide");
const api_json = @embedFile("cyber_api");

/// 스크립트가 쓰는 표준 모듈. 로더의 허용 목록에서 의존일 뿐인 core, meta, c를 뺀 것이다.
pub const modules = [_][]const u8{ "math", "json", "toon", "regex", "peg", "time", "path", "random", "numeric", "test" };

/// 시스템 프롬프트에 싣는 절.
const body_sections = [_][]const u8{ "Principles", "Write this, not that" };
/// 싣지 않는 절: `cyber` 명령을 쓰는 법이라 세션에 맞지 않는다. 세션에서 코드를 돌리는 법은 호스트 덧붙임이 말한다.
const left_out = [_][]const u8{"Running and checking code"};
/// help(name)의 주제. 묶음과 이름은 cyber src/doc_cli.zig의 `skill_refs`와 같다.
const Topic = struct { name: []const u8, about: []const u8, sections: []const []const u8 };
const topics = [_]Topic{
    .{ .name = "python", .about = "Python habits that differ, features Cyber does not have", .sections = &.{ "Same as Python", "Differences from Python", "Missing features" } },
    .{ .name = "methods", .about = "methods of str, []T and Map, sorting", .sections = &.{ "Methods that exist", "Sorting" } },
    .{ .name = "modules", .about = "the modules you can use", .sections = &.{"Modules"} },
    .{ .name = "ownership", .about = "?T, !T, try, references and borrows", .sections = &.{ "Errors and Option (instead of exceptions)", "Values, references, borrows" } },
    .{ .name = "errors", .about = "compile errors and panics whose message does not say the fix", .sections = &.{"Errors whose message does not say the fix"} },
    .{ .name = "examples", .about = "short programs that run", .sections = &.{"Examples"} },
};

fn contains(list: []const []const u8, name: []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, x, name)) return true;
    return false;
}

/// `## title` 절. 제목 줄부터 다음 `## ` 앞까지다.
const Sections = struct {
    pos: usize,
    fn next(self: *Sections) ?struct { title: []const u8, text: []const u8 } {
        if (self.pos >= guide_md.len) return null;
        const start = self.pos;
        const end = if (std.mem.indexOfPos(u8, guide_md, start, "\n## ")) |i| i + 1 else guide_md.len;
        self.pos = end;
        const text = guide_md[start..end];
        const eol = std.mem.indexOfScalar(u8, text, '\n') orelse text.len;
        return .{ .title = text[3..eol], .text = text };
    }
};
fn intro() []const u8 {
    return guide_md[0 .. (std.mem.indexOf(u8, guide_md, "\n## ") orelse guide_md.len) + 1];
}
fn sections() Sections {
    return .{ .pos = intro().len };
}
fn section(title: []const u8) ?[]const u8 {
    var it = sections();
    while (it.next()) |s| if (std.mem.eql(u8, s.title, title)) return s.text;
    return null;
}

/// 안내의 절마다 자리가 하나인지 본다. cyber가 절을 더하거나 이름을 바꾸면 그 제목을 돌려준다.
pub fn misplaced() ?[]const u8 {
    var it = sections();
    while (it.next()) |s| {
        var n: usize = @intFromBool(contains(&body_sections, s.title));
        n += @intFromBool(contains(&left_out, s.title));
        for (topics) |t| n += @intFromBool(contains(t.sections, s.title));
        if (n != 1) return s.title;
    }
    for (body_sections ++ left_out) |title| if (section(title) == null) return title;
    for (topics) |t| for (t.sections) |title| if (section(title) == null) return title;
    return null;
}

/// 시스템 프롬프트에 싣는 부분: 머리말, 두 절, help 주제의 표.
pub fn body(gpa: std.mem.Allocator) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(gpa, intro());
    for (body_sections) |title| {
        try out.appendSlice(gpa, section(title).?);
        try out.append(gpa, '\n');
    }
    try out.appendSlice(gpa, "## Where to read next\n\n");
    try writeIndex(gpa, &out);
    return out.items;
}

fn writeIndex(gpa: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    try out.appendSlice(gpa, "`print(help(name))` prints one of these:\n\n");
    for (topics) |t| try out.print(gpa, "- `{s}`: {s}\n", .{ t.name, t.about });
    try out.appendSlice(gpa, "- a module name, for its functions and types: ");
    for (modules, 0..) |m, i| try out.print(gpa, "{s}`{s}`", .{ if (i == 0) "" else ", ", m });
    try out.append(gpa, '\n');
}

/// help(name)의 글. 빈 이름은 주제의 목록이고, 모르는 이름은 그렇다고 말하고 목록을 붙인다.
pub fn help(gpa: std.mem.Allocator, name: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    for (topics) |t| {
        if (!std.mem.eql(u8, t.name, name)) continue;
        for (t.sections, 0..) |title, i| {
            if (i > 0) try out.append(gpa, '\n');
            const text = section(title).?;
            if (std.mem.eql(u8, title, "Modules")) try writeModules(gpa, &out, text) else try out.appendSlice(gpa, std.mem.trimEnd(u8, text, "\n"));
            try out.append(gpa, '\n');
        }
        return out.items;
    }
    if (contains(&modules, name)) {
        try writeApi(gpa, &out, name);
        return out.items;
    }
    // 긴 이름은 되돌려 주지 않는다.
    if (name.len > 64) try out.appendSlice(gpa, "There is no help for that name. ") else if (name.len > 0) try out.print(gpa, "There is no help for `{s}`. ", .{name});
    try writeIndex(gpa, &out);
    return out.items;
}

/// "Modules" 절에서 스크립트가 쓸 수 있는 모듈의 항목만 남긴다. 나머지(os, http, spawn ...)는 세션에 없다.
fn writeModules(gpa: std.mem.Allocator, out: *std.ArrayList(u8), text: []const u8) !void {
    try out.appendSlice(gpa, "## Modules\n\nImport with `use name`. Only these load here:\n\n");
    var described: [modules.len]bool = @splat(false);
    var lines = std.mem.splitScalar(u8, text, '\n');
    var keep = false;
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "- ")) {
            keep = false;
            // 설명이 있는 항목은 "- `a`: ..."이거나 "- `a`, `b`: ..."다.
            const colon = std.mem.indexOf(u8, line, "`: ") orelse continue;
            for (modules, 0..) |m, i| {
                var buf: [32]u8 = undefined;
                const quoted = std.fmt.bufPrint(&buf, "`{s}`", .{m}) catch unreachable;
                if (std.mem.indexOf(u8, line[0 .. colon + 1], quoted) != null) {
                    keep = true;
                    described[i] = true;
                }
            }
        } else if (!std.mem.startsWith(u8, line, "  ")) keep = false;
        if (keep) try out.print(gpa, "{s}\n", .{line});
    }
    for (modules, described) |m, done| if (!done) try out.print(gpa, "- `{s}`\n", .{m});
    try out.appendSlice(gpa, "\n`print(help('json'))` prints the functions and types of a module.\n");
}

fn str(o: std.json.ObjectMap, key: []const u8) []const u8 {
    const v = o.get(key) orelse return "";
    return if (v == .string) v.string else "";
}
/// 문서의 첫 문장. 시그니처만으로 뜻이 모자랄 때를 위한 것이라 길면 자른다.
fn firstSentence(doc: []const u8) []const u8 {
    const line = doc[0 .. std.mem.indexOfScalar(u8, doc, '\n') orelse doc.len];
    return line[0 .. if (std.mem.indexOf(u8, line, ". ")) |i| i + 1 else line.len];
}
fn writeFn(gpa: std.mem.Allocator, out: *std.ArrayList(u8), indent: []const u8, f: std.json.ObjectMap) !void {
    try out.print(gpa, "{s}fn {s}", .{ indent, str(f, "sig") });
    const doc = firstSentence(str(f, "doc"));
    if (doc.len > 0) try out.print(gpa, "  -- {s}", .{doc});
    try out.append(gpa, '\n');
}

fn writeApi(gpa: std.mem.Allocator, out: *std.ArrayList(u8), module: []const u8) !void {
    const parsed = try std.json.parseFromSlice(std.json.Value, gpa, api_json, .{});
    defer parsed.deinit();
    const root = parsed.value.object;
    try out.print(gpa, "Module `{s}` (`use {s}`)\n\n", .{ module, module });
    for (root.get("funcs").?.array.items) |f| {
        if (std.mem.eql(u8, str(f.object, "module"), module)) try writeFn(gpa, out, "", f.object);
    }
    for (root.get("types").?.array.items) |ty| {
        const o = ty.object;
        if (!std.mem.eql(u8, str(o, "module"), module)) continue;
        try out.print(gpa, "\ntype {s} ({s})", .{ str(o, "syntax"), str(o, "kind") });
        const doc = firstSentence(str(o, "doc"));
        if (doc.len > 0) try out.print(gpa, "  -- {s}", .{doc});
        try out.append(gpa, '\n');
        for ([_][]const u8{ "funcs", "methods" }) |key| {
            for (o.get(key).?.array.items) |f| try writeFn(gpa, out, "    ", f.object);
        }
    }
}

test "안내의 절마다 자리가 하나다" {
    if (misplaced()) |title| {
        std.debug.print("agent-guide.md의 절 `{s}`의 자리를 guide.zig에 정한다\n", .{title});
        return error.Misplaced;
    }
}

test "help: 주제와 모듈마다 글이 있고 없는 모듈은 나오지 않는다" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for (topics) |t| try std.testing.expect(std.mem.startsWith(u8, try help(a, t.name), "## "));
    for (modules) |m| try std.testing.expect(std.mem.indexOf(u8, try help(a, m), "\nfn ") != null);
    const mods = try help(a, "modules");
    for ([_][]const u8{ "- `os`", "- `http`", "spawn", "- `meta`" }) |no| try std.testing.expect(std.mem.indexOf(u8, mods, no) == null);
    for (modules) |m| try std.testing.expect(std.mem.indexOf(u8, mods, try std.fmt.allocPrint(a, "`{s}`", .{m})) != null);
    try std.testing.expect(std.mem.startsWith(u8, try help(a, "os"), "There is no help for `os`."));
}
