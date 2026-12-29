const std = @import("std");
const source = @import("vibelang_source");

pub fn main() !void {
    const code = "#!/usr/bin/env node\n// @vibe\nconst n = 1\n";
    if (source.hasVibeDirective("index.ts", code)) std.debug.print("index.ts uses VibeLang\n", .{});
    if (source.hasVibeDirective("index.d.ts", code)) return error.UnexpectedDeclaration;
}
