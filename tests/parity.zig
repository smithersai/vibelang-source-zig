//! JSON batch driver for the reference comparisons, never linked by consumers.
const std = @import("std");
const api = @import("vibelang_source");

const Case = struct {
    op: enum { hasVibeDirective, fileHasVibeDirective, isVibeLangFile, resolveSource, listSources },
    file: []const u8,
    text: []const u8 = "",

    fn write(self: Case, a: std.mem.Allocator, io: std.Io, w: *std.Io.Writer) !void {
        switch (self.op) {
            .hasVibeDirective => try std.json.Stringify.value(api.hasVibeDirective(self.file, self.text), .{}, w),
            .fileHasVibeDirective => try std.json.Stringify.value(try api.fileHasVibeDirective(io, self.file), .{}, w),
            .isVibeLangFile => try std.json.Stringify.value(try api.isVibeLangFile(io, self.file), .{}, w),
            .resolveSource => try std.json.Stringify.value(try api.resolveSource(a, io, self.file), .{}, w),
            .listSources => {
                var list = try api.listSources(a, io, self.file);
                defer list.deinit();
                try std.json.Stringify.value(list.paths, .{}, w);
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    var in_buf: [4096]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &in_buf);
    const bytes = try input.interface.allocRemaining(a, .limited(16 << 20));
    const cases = try std.json.parseFromSliceLeaky([]const Case, a, bytes, .{});
    var out_buf: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writer(init.io, &out_buf);
    const w = &output.interface;
    try w.writeByte('[');
    for (cases, 0..) |case, i| {
        if (i > 0) try w.writeByte(',');
        case.write(a, init.io, w) catch |err| {
            const code: []const u8 = switch (err) {
                error.InvalidPath => "ERR_INVALID_ARG_VALUE",
                error.FileNotFound => "ENOENT",
                error.NotDir => "ENOTDIR",
                error.SymLinkLoop => "ELOOP",
                else => return err,
            };
            try std.json.Stringify.value(.{ .failure = code }, .{}, w);
        };
    }
    try w.writeByte(']');
    try w.flush();
}
