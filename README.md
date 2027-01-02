# vibelang-source-zig

A source file has moved from `card.tsx` to `card.vibex`. A test still
opens the old name. Use `resolveSource` to find the replacement, giving
the exact file first priority. Use `hasVibeDirective` to recognize
TypeScript files that opt into VibeLang without a rename.

This Zig 0.17.1 library implements the five helpers exported by
[`vibelang/source`](https://www.npmjs.com/package/vibelang/v/0.0.16).
It reuses [Node path and filesystem support](https://github.com/smithersai/effect-platform-node-shared-zig).
The library reads trusted POSIX worktrees. It does not run the compiler,
rewrite imports, modify files or register a loader.

## Try it

Use a fresh directory on Linux x86-64 with Git, Zig 0.17.1 and network
access. Zig fetches the dependencies pinned in [build.zig.zon](build.zig.zon)
on the first build. Keep the same shell for the steps below.

```sh
git clone https://github.com/smithersai/vibelang-source-zig.git
cd vibelang-source-zig
zig build example
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
```

[The example](examples/demo.zig) writes `index.ts uses VibeLang` to
standard error. Both modes should pass all tests. A first build can
take several minutes.

## Look up a source file

| Call | Behavior |
| --- | --- |
| `hasVibeDirective(file, text)` | Check the name and contents in memory. No filesystem access. |
| `fileHasVibeDirective(io, file)` | Read the directive from an eligible regular file. Missing files return false. |
| `isVibeLangFile(io, file)` | Recognize a `.vibe` or `.vibex` name even when absent. Check other files for a directive. |
| `resolveSource(a, io, file)` | Return an owned absolute path or null. Free a returned slice with `a.free`. |
| `listSources(a, io, directory)` | Return immediate files in JavaScript UTF-16 sort order. Read `.paths` until you call `.deinit()` once. |

`io` is a `std.Io` and `a` is a `std.mem.Allocator`. The four disk
operations return error unions. Relative paths use the process working
directory. Listing and lookup normalize paths before following symlinks.
An exact directory blocks the rename fallback. A dangling link counts
as missing. A link cycle is an error.

The rules differ on purpose.

- Only missing `.ts` and `.tsx` names try `.vibe` and `.vibex`, respectively.
  Listing includes these four source extensions. Both operations exclude
  `.d.ts`, `.d.vibe.ts` and `.d.vibex.ts` from source selection. An exact
  existing declaration can still be resolved.
- A directive applies to `.ts`, `.tsx`, `.mts` and `.cts` files. Declaration
  forms such as `a.d.css.ts` are ineligible even though listing includes
  that name. Names are case sensitive.
- Use `// @vibe` at the very start, after an optional UTF-8 byte order mark
  and optional shebang line. Only spaces or tabs may follow on that line.
  Disk reads stream the prefix so a long shebang cannot hide the next line.

Use valid UTF-8 paths without NUL bytes. Keep the working directory,
files and symlinks stable during a call. Paths may escape the starting
directory. Error names follow Zig. Windows filesystem semantics are
outside the tested scope.

## Use a separate consumer

From inside the clone, create a sibling project.

```sh
cd ..
mkdir source_consumer
cd source_consumer
zig init
```

Add this entry inside `.dependencies` in the consumer's `build.zig.zon`.

```zig
.vibelang_source = .{ .path = "../vibelang-source-zig" },
```

In `build.zig`, immediately after the declaration of `exe`, add the import.

```zig
const dep = b.dependency("vibelang_source", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("vibelang_source", dep.module("vibelang_source"));
```

Replace `src/main.zig` in the consumer with this program.

```zig
const std = @import("std");
const source = @import("vibelang_source");

pub fn main(init: std.process.Init) !void {
    const file = try source.resolveSource(init.gpa, init.io, "card.tsx") orelse return error.MissingCard;
    defer init.gpa.free(file);
    const slash = std.mem.findScalarLast(u8, file, '/') orelse return error.ExpectedAbsolute;
    std.debug.print("{s}\n", .{file[slash + 1 ..]});
}
```

Run these commands from `source_consumer`. The program writes each file
name to standard error. The middle run verifies that an exact file wins.
The final run checks rollback.

```sh
touch card.vibex
zig build run
# card.vibex
touch card.tsx
zig build run
# card.tsx
rm card.tsx
zig build run
# card.vibex
```

After any upgrade checks, leave the directory and remove only the
scratch consumer you created.

## Upgrade and roll back

The current revision uses [file service 0.2.0](https://github.com/smithersai/effect-platform-node-shared-zig/commit/8a8b074619b46d2934859a6a2cbd7bdec0b7536d).
Source lookup and directory listing use the file service’s POSIX resolver.
Path handling stays the same as in 0.1.1.
For example, `./unused/../index.ts/` and `index.ts` select the same source.
The intermediate directory need not exist. An absolute input does not
require reading the working directory. Existing call sites and file
formats still work.
Directive checks read the current prefix on each call. An edit can change
the result even when file size and modification time are identical.

When upgrading from [0.1.0](https://github.com/smithersai/vibelang-source-zig/commit/eb957d9274647479b756ba92edde3c897c571664),
save the consumer manifest. From `source_consumer` with a clean,
disposable library checkout at the old revision, record its commit.

```sh
lib=../vibelang-source-zig
old=$(git -C "$lib" rev-parse HEAD)
git -C "$lib" fetch origin main
git -C "$lib" switch --detach origin/main
```

Replay the three lookups with the same consumer. To roll back a path
dependency, run `git -C "$lib" switch --detach "$old"` and repeat the
lookups. An archive consumer instead updates the URL and Zig hash
together and restores the saved manifest to roll back.

## Check against the published packages

From the library checkout use Node 24.22.2 and npm. Only these reference
tests need Node. The compiler binaries are optional and are omitted.

```sh
npm ci --prefix tests --ignore-scripts --omit=optional --no-audit --no-fund
zig build parity
```

Expect 2,107 comparisons for each of 0.0.13, 0.0.15 and 0.0.16. The
[suite](tests/parity.mjs) creates and removes its own temporary directory.
It exercises all five exports, including non-BMP filenames, links, broken
parents and first lines on either side of the 4 KiB boundary.

Remove `tests/node_modules`, `.zig-cache`, `zig-pkg` and `zig-out` in
the scratch clone to clean local dependencies and build outputs.
See [the changelog](CHANGELOG.md) and [MIT license](LICENSE).
