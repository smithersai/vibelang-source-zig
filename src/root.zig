//! VibeLang source lookup for trusted POSIX worktrees.
//! The disk operations follow symbolic links and use the process cwd.
//! They are not a filesystem sandbox.
const std = @import("std");
const shared = @import("platform_shared");
const Allocator = std.mem.Allocator;
const Reader = std.Io.Reader;
const Text = []const u8;
const path = shared.node_path.posix;

fn ends(s: Text, suffix: Text) bool {
    return std.mem.endsWith(u8, s, suffix);
}

fn native(file: Text) bool {
    return ends(file, ".vibe") or ends(file, ".vibex");
}

/// Listing and rename lookup exclude just these compiler outputs.
fn sourceName(file: Text) bool {
    if (native(file) or ends(file, ".tsx")) return true;
    return ends(file, ".ts") and !ends(file, ".d.ts") and
        !ends(file, ".d.vibe.ts") and !ends(file, ".d.vibex.ts");
}

/// Directives have a different contract. In particular .mts and .cts
/// qualify, but .d.<extension>.ts declarations do not.
fn eligible(file: Text) bool {
    if (ends(file, ".tsx")) return true;
    if (ends(file, ".mts")) return !ends(file, ".d.mts");
    if (ends(file, ".cts")) return !ends(file, ".d.cts");
    if (!ends(file, ".ts") or ends(file, ".d.ts")) return false;
    const stem = file[0 .. file.len - 3];
    const dot = std.mem.findScalarLast(u8, stem, '.') orelse return true;
    const extension = stem[dot + 1 ..];
    return !ends(stem[0..dot], ".d") or extension.len == 0 or
        std.mem.findAny(u8, extension, "/\\") != null;
}

fn next(reader: *Reader) !?u8 {
    return reader.takeByte() catch |err| switch (err) {
        error.EndOfStream => null,
        else => return err,
    };
}

/// Consume just the optional BOM, optional shebang and first directive.
/// Long first lines neither require a file-sized buffer nor imply EOF.
fn directive(reader: *Reader) !bool {
    var first = try next(reader);
    if (first == 0xef) {
        if (try next(reader) != 0xbb or try next(reader) != 0xbf) return false;
        first = try next(reader);
    }
    if (first == '#') {
        if (try next(reader) != '!') return false;
        while (try next(reader)) |c| {
            if (c == '\n') break;
        } else return false;
        first = try next(reader);
    }
    if (first != '/') return false;
    for ("/ @vibe") |c| {
        if (try next(reader) != c) return false;
    }
    while (try next(reader)) |c| switch (c) {
        ' ', '\t' => continue,
        '\r', '\n' => return true,
        else => return false,
    };
    return true;
}

/// Check a file name and its in-memory source without accessing the disk.
pub fn hasVibeDirective(file: Text, text: Text) bool {
    if (!eligible(file)) return false;
    var reader = Reader.fixed(text);
    return directive(&reader) catch unreachable;
}

fn invalid(s: Text) bool {
    return std.mem.findScalar(u8, s, 0) != null or !std.unicode.utf8ValidateSlice(s);
}

fn metadata(io: std.Io, file: Text) !?shared.Info {
    const fs = shared.NodeFileSystem{ .io = io, .dir = .cwd() };
    return fs.stat(file) catch |err| switch (err) {
        error.FileNotFound, error.NotDir => null,
        else => return err,
    };
}

/// Read the directive of a regular TypeScript file. Missing files return false.
pub fn fileHasVibeDirective(io: std.Io, file: Text) !bool {
    if (invalid(file) or !eligible(file)) return false;
    const info = try metadata(io, file) orelse return false;
    if (info.kind != .file) return false;
    const handle = try std.Io.Dir.cwd().openFile(io, file, .{});
    defer handle.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = handle.reader(io, &buffer);
    return directive(&reader.interface) catch |err| return reader.err orelse err;
}

/// Native file names count even when missing. Other names require a directive.
pub fn isVibeLangFile(io: std.Io, file: Text) !bool {
    if (invalid(file)) return false;
    return native(file) or try fileHasVibeDirective(io, file);
}

/// Resolve against the process cwd, normalizing before following links.
fn absolute(a: Allocator, io: std.Io, name: Text) ![]u8 {
    if (invalid(name)) return error.InvalidPath;
    const cwd = if (path.isAbsolute(name)) null else try std.process.currentPathAlloc(io, a);
    defer if (cwd) |dir| a.free(dir);
    const root = if (cwd) |dir| dir else "";
    const result = try path.joinAlloc(a, &.{ root, name });
    // Node resolve drops a trailing slash. Its join operation preserves it.
    if (result.len > 1 and ends(result, "/")) {
        errdefer a.free(result);
        return a.realloc(result, result.len - 1);
    }
    return result;
}

/// Return an owned absolute path or null. Existing non-files shadow siblings.
/// Only missing TypeScript names are candidates for the rename fallback.
pub fn resolveSource(a: Allocator, io: std.Io, file: Text) !?[]u8 {
    const exact = try absolute(a, io, file);
    errdefer a.free(exact);
    if (try metadata(io, exact)) |info| {
        if (info.kind == .file) return exact;
        a.free(exact);
        return null;
    }
    if (!sourceName(exact) or native(exact)) {
        a.free(exact);
        return null;
    }

    const jsx = ends(exact, ".tsx");
    const base = exact[0 .. exact.len - @as(usize, if (jsx) 4 else 3)];
    const sibling = try std.mem.concat(a, u8, &.{ base, if (jsx) ".vibex" else ".vibe" });
    errdefer a.free(sibling);
    if (try metadata(io, sibling)) |info| {
        if (info.kind == .file) {
            a.free(exact);
            return sibling;
        }
    }
    a.free(sibling);
    a.free(exact);
    return null;
}

pub const Sources = struct {
    arena: std.heap.ArenaAllocator,
    paths: []const Text,

    /// Release all paths, including the list itself, in one operation.
    pub fn deinit(self: *Sources) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

const Entry = struct {
    file: Text,
    key: []const u16,

    fn before(_: void, lhs: Entry, rhs: Entry) bool {
        return std.mem.order(u16, lhs.key, rhs.key) == .lt;
    }
};

/// List regular source files immediately below directory, in JavaScript
/// string order. Returned paths preserve symlink names. Call deinit once.
pub fn listSources(a: Allocator, io: std.Io, directory: Text) !Sources {
    var storage = std.heap.ArenaAllocator.init(a);
    errdefer storage.deinit();
    const owned = storage.allocator();
    const root = try absolute(a, io, directory);
    defer a.free(root);
    var dir = try std.Io.Dir.openDirAbsolute(io, root, .{ .iterate = true });
    defer dir.close(io);

    var scratch = std.heap.ArenaAllocator.init(a);
    defer scratch.deinit();
    const tmp = scratch.allocator();
    var entries: std.ArrayList(Entry) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (!sourceName(entry.name)) continue;
        const file = try path.joinAlloc(tmp, &.{ root, entry.name });
        const info = try metadata(io, file) orelse continue;
        if (info.kind != .file) continue;
        // A supplementary character sorts before U+E000 in UTF-16.
        const key = try std.unicode.utf8ToUtf16LeAlloc(tmp, entry.name);
        for (key) |*unit| unit.* = std.mem.littleToNative(u16, unit.*);
        try entries.append(tmp, .{ .file = file, .key = key });
    }
    std.mem.sort(Entry, entries.items, {}, Entry.before);
    const paths = try owned.alloc(Text, entries.items.len);
    for (paths, entries.items) |*dest, entry| dest.* = try owned.dupe(u8, entry.file);
    return .{ .arena = storage, .paths = paths };
}

test {
    _ = @import("tests.zig");
}

test "a failed read cannot be mistaken for end of input" {
    var reader = Reader.failing;
    var prefix = "// @vibe".*;
    reader.buffer = &prefix;
    reader.end = prefix.len;
    try std.testing.expectError(error.ReadFailed, directive(&reader));
}
