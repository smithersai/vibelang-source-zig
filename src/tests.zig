const std = @import("std");
const api = @import("root.zig");
const t = std.testing;

test "directives follow only a BOM and shebang" {
    const mark = "// @vibe";
    for ([_][]const u8{ mark, "\xef\xbb\xbf" ++ mark, mark ++ "\t \r\ncode", "#!/usr/bin/env tsx\n" ++ mark, "\xef\xbb\xbf#!\r\n" ++ mark, mark ++ "\rX" }) |s|
        try t.expect(api.hasVibeDirective("x.ts", s));
    for ([_][]const u8{ "", " ", " " ++ mark, "#!" ++ mark, "#x\n" ++ mark, "\n" ++ mark, "// @vibes", mark ++ "\t#", "\xef", "\xef\xbb", "/* @vibe */" }) |s|
        try t.expect(!api.hasVibeDirective("x.ts", s));
}

test "directive suffixes differ from source listing and rename rules" {
    for ([_][]const u8{ "x.ts", "x.tsx", "x.mts", "x.cts", "a.d.tsx", ".ts", "d.ts", "a.d..ts", "x.d.a.mts", "x.d.a/b.ts", "x.d.a\\b.ts" }) |name|
        try t.expect(api.hasVibeDirective(name, "// @vibe"));
    for ([_][]const u8{ "x.js", "x.TS", "x.vibe", ".d.ts", "x.d.ts", "x.d.mts", "x.d.cts", "x.d.foo.ts", "x.d.vibex.ts" }) |name|
        try t.expect(!api.hasVibeDirective(name, "// @vibe"));
}

test "rename and enumerate a trusted source directory" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "index.vibe", .data = "" });
    const request = try std.mem.concat(a, u8, &.{ root, "/index.ts" });
    defer a.free(request);
    const found = (try api.resolveSource(a, t.io, request)).?;
    defer a.free(found);
    try t.expect(try api.isVibeLangFile(t.io, found));
    var listing = try api.listSources(a, t.io, root);
    defer listing.deinit();
    try t.expectEqual(1, listing.paths.len);
    try t.expectEqualStrings(found, listing.paths[0]);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "index.ts", .data = "// @vibe" });
    try t.expect(try api.fileHasVibeDirective(t.io, request));
    const exact = (try api.resolveSource(a, t.io, request)).?;
    defer a.free(exact);
    try t.expectEqualStrings(request, exact);

    // Exercise both cwd branches against the same real file.
    const cwd = try std.process.currentPathAlloc(t.io, a);
    defer a.free(cwd);
    const relative = try @import("platform_shared").node_path.relativePosixAlloc(a, cwd, cwd, root);
    defer a.free(relative);
    const input = try std.mem.concat(a, u8, &.{ relative, "/unused/../index.ts/" });
    defer a.free(input);
    const normalized = (try api.resolveSource(a, t.io, input)).?;
    defer a.free(normalized);
    try t.expectEqualStrings(exact, normalized);
}

test "listing follows links, orders UTF-16 names and excludes nested files" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    try tmp.dir.createDirPath(t.io, "dir.ts");
    for ([_][]const u8{ "\u{e000}.ts", "😀.ts", "a.d.css.ts", "a.d.ts", "a.d.vibe.ts", "a.d.vibex.ts", "b.mts", "main.vibex", "dir.ts/nested.ts" }) |file|
        try tmp.dir.writeFile(t.io, .{ .sub_path = file, .data = "" });
    try tmp.dir.symLink(t.io, "main.vibex", "alias.tsx", .{});
    try tmp.dir.symLink(t.io, "absent", "missing.ts", .{});
    var listing = try api.listSources(a, t.io, root);
    defer listing.deinit();
    const names = [_][]const u8{ "a.d.css.ts", "alias.tsx", "main.vibex", "😀.ts", "\u{e000}.ts" };
    try t.expectEqual(names.len, listing.paths.len);
    for (listing.paths, names) |path, name| try t.expectEqualStrings(name, path[root.len + 1 ..]);
}

test "only a missing source name redirects" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    try tmp.dir.createDirPath(t.io, "dir.ts");
    for ([_][]const u8{ "dir.vibe", "a.d.vibe", "old.vibex", "file" }) |file|
        try tmp.dir.writeFile(t.io, .{ .sub_path = file, .data = "" });
    try tmp.dir.symLink(t.io, "absent", "old.tsx", .{});
    for ([_][]const u8{ "/dir.ts", "/a.d.ts", "/absent.ts", "/absent.vibe", "/file/x.ts", "/file.tsx" }) |part| {
        const request = try std.mem.concat(a, u8, &.{ root, part });
        defer a.free(request);
        try t.expect(try api.resolveSource(a, t.io, request) == null);
    }
    const request = try std.mem.concat(a, u8, &.{ root, "/x/../old.tsx/" });
    defer a.free(request);
    const found = (try api.resolveSource(a, t.io, request)).?;
    defer a.free(found);
    try t.expectEqualStrings("/old.vibex", found[root.len..]);
}

test "disk inspection streams past 4096 bytes and handles missing files" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    const file = try std.mem.concat(a, u8, &.{ root, "/large.ts" });
    defer a.free(file);
    try t.expect(!try api.isVibeLangFile(t.io, file));
    const spaces: [4088]u8 = @splat(' ');
    const shebang: [8192]u8 = @splat('a');
    try tmp.dir.writeFile(t.io, .{ .sub_path = "large.ts", .data = "// @vibe" ++ &spaces ++ "x" });
    try t.expect(!try api.isVibeLangFile(t.io, file));
    try tmp.dir.writeFile(t.io, .{ .sub_path = "large.ts", .data = "#!" ++ &shebang ++ "\n// @vibe\n" });
    try t.expect(try api.isVibeLangFile(t.io, file));
    try t.expect(try api.isVibeLangFile(t.io, "absent.vibex"));
    try t.expect(!try api.isVibeLangFile(t.io, "bad\x00.vibe"));
    try t.expect(!try api.fileHasVibeDirective(t.io, "bad\x00.ts"));
    try t.expect(!try api.fileHasVibeDirective(t.io, "skip.js"));
    try t.expectError(error.InvalidPath, api.resolveSource(a, t.io, "bad\x00.ts"));
}

test "report a symlink cycle rather than silently falling back" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    try tmp.dir.symLink(t.io, "cycle.ts", "cycle.ts", .{});
    const file = try std.mem.concat(a, u8, &.{ root, "/cycle.ts" });
    defer a.free(file);
    try t.expectError(error.SymLinkLoop, api.resolveSource(a, t.io, file));
    try t.expectError(error.SymLinkLoop, api.listSources(a, t.io, root));
    try t.expectError(error.SymLinkLoop, api.fileHasVibeDirective(t.io, file));
}

fn exercise(a: std.mem.Allocator, root: []const u8) !void {
    const slashed = try std.mem.concat(a, u8, &.{ root, "/" });
    defer a.free(slashed);
    var list = try api.listSources(a, t.io, slashed);
    defer list.deinit();
    const request = try std.mem.concat(a, u8, &.{ root, "/a.ts" });
    defer a.free(request);
    const file = (try api.resolveSource(a, t.io, request)).?;
    defer a.free(file);
    try t.expectEqualStrings(list.paths[0], file);
    try t.expect(try api.resolveSource(a, t.io, ".") == null);
}

test "all intermediate allocations are released on failure" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", t.allocator);
    defer t.allocator.free(root);
    try tmp.dir.writeFile(t.io, .{ .sub_path = "a.vibe", .data = "" });
    try t.checkAllAllocationFailures(t.allocator, exercise, .{root});
}

test "a failed fallback stat releases both allocated paths" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    try tmp.dir.symLink(t.io, "loop.vibe", "loop.vibe", .{});
    const request = try std.mem.concat(a, u8, &.{ root, "/loop.ts" });
    defer a.free(request);
    try t.expectError(error.SymLinkLoop, api.resolveSource(a, t.io, request));
}

test "a same-size edit with the same modification time changes the directive" {
    const Host = struct {
        threadlocal var calls: usize = 0;

        fn stat(ctx: ?*anyopaque, dir: std.Io.Dir, name: []const u8, options: std.Io.Dir.StatFileOptions) std.Io.Dir.StatFileError!std.Io.File.Stat {
            var entry = try t.io.vtable.dirStatFile(ctx, dir, name, options);
            calls += 1;
            entry.mtime = .{ .nanoseconds = 1_735_116_390_032_999_999 };
            return entry;
        }
    };
    var table = t.io.vtable.*;
    table.dirStatFile = Host.stat;
    const io = std.Io{ .userdata = t.io.userdata, .vtable = &table };
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const a = t.allocator;
    const root = try tmp.dir.realPathFileAlloc(t.io, ".", a);
    defer a.free(root);
    const file = try std.mem.concat(a, u8, &.{ root, "/card.ts" });
    defer a.free(file);

    const enabled = "// @vibe\n";
    const disabled = "// plain\n";
    try t.expectEqual(enabled.len, disabled.len);
    for ([_]bool{ true, false, true }) |expected| {
        try tmp.dir.writeFile(t.io, .{ .sub_path = "card.ts", .data = if (expected) enabled else disabled });
        const before = Host.calls;
        try t.expectEqual(expected, try api.fileHasVibeDirective(io, file));
        try t.expectEqual(before + 1, Host.calls);
        try t.expectEqual(expected, try api.isVibeLangFile(io, file));
        try t.expectEqual(before + 2, Host.calls);
    }
}
