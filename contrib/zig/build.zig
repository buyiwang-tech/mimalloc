// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");
const builtin = @import("builtin");

// The build system API changed in Zig 0.17 and is not compatible with 0.15/0.16.
comptime {
    if (builtin.zig_version.major != 0 or builtin.zig_version.minor < 17) {
        @compileError("mimalloc requires Zig 0.17.0 or later");
    }
}

/// A C define parsed from `MIMALLOC_DEFINES` or `-Ddefines=...`.
const Define = struct {
    name: []const u8,
    value: ?[]const u8,
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const t = target.result;

    // ------------------------------------------------------------------
    // Locate the mimalloc sources: `-Dmimalloc-src-dir`, `MIMALLOC_SRC_DIR`,
    // or the enclosing repository (`../../` from this `contrib/zig` directory).
    // ------------------------------------------------------------------
    const src_dir: std.Build.LazyPath = if (b.option(
        []const u8,
        "mimalloc-src-dir",
        "Path to the mimalloc source tree (containing include/ and src/)",
    )) |dir|
        sourceDir(b, dir)
    else if (env(b, "MIMALLOC_SRC_DIR")) |dir|
        sourceDir(b, dir)
    else
        b.path("../..");

    // ------------------------------------------------------------------
    // Build options (mirroring the Rust features of `contrib/rust`).
    // ------------------------------------------------------------------
    const secure = parseSecure(b.option(
        []const u8,
        "secure",
        "Security mitigations: off (default), basic, checked, or full",
    ) orelse "off");
    const is_override = b.option(bool, "override", "Also override malloc, free, etc. in the final binary") orelse false;
    const debug = b.option(bool, "debug", "Build mimalloc with assertions and internal checks") orelse false;
    const debug_in_debug = b.option(bool, "debug-in-debug", "As -Ddebug, but only in Debug builds") orelse false;
    const local_dynamic_tls = b.option(bool, "local-dynamic-tls", "Use the local-dynamic TLS model") orelse false;
    const no_thp = b.option(bool, "no-thp", "Disable transparent huge pages by default on Linux") orelse false;
    const win_direct_tls = b.option(bool, "win-direct-tls", "Use only direct TLS slots on Windows") orelse false;
    const opt_arch = b.option(bool, "opt-arch", "Enable architecture specific optimizations") orelse false;
    const mte = b.option(bool, "mte", "Use memory tagging (aarch64 Linux/Android/macOS)") orelse false;
    const pac = b.option(bool, "pac", "Sign pointers with pointer authentication (aarch64 Linux/Android/macOS)") orelse false;
    const env_prefix = b.option([]const u8, "env-prefix", "Environment option prefix (at most 16 identifier characters)");

    const is_apple = t.os.tag.isDarwin();
    const is_windows = t.os.tag == .windows;
    const is_musl = t.abi.isMusl();
    const hw_os = t.cpu.arch == .aarch64 and (is_apple or t.os.tag == .linux or t.abi.isAndroid());

    if (mte and !hw_os) {
        std.debug.panic("the `mte` option is only supported on aarch64 Linux, Android, and macOS targets", .{});
    }
    if (pac and !hw_os) {
        std.debug.panic("the `pac` option is only supported on aarch64 Linux, Android, and macOS targets", .{});
    }

    // extra defines from `-Ddefines=...` and `MIMALLOC_DEFINES`; these take
    // precedence over the defines implied by the build options
    var user: std.ArrayList(Define) = .empty;
    if (b.option([]const u8, "defines", "Extra C defines, e.g. \"MI_DEBUG=3 MI_SKIP_COLLECT_ON_EXIT=1\"")) |spec| {
        appendDefines(b, &user, spec);
    }
    if (env(b, "MIMALLOC_DEFINES")) |spec| {
        appendDefines(b, &user, spec);
    }

    var flags: std.ArrayList([]const u8) = .empty;

    // build options -> defines
    if (debug or (debug_in_debug and optimize == .debug)) {
        addDefine(b, &flags, user.items, "MI_DEBUG", "2");
    } else {
        addDefine(b, &flags, user.items, "MI_DEBUG", "0");
        addDefine(b, &flags, user.items, "NDEBUG", "1");
    }

    if (mte) {
        addDefine(b, &flags, user.items, "MI_MTE", "2");
    }
    if (pac) {
        addDefine(b, &flags, user.items, "MI_PAC", "2");
    }

    switch (secure) {
        4 => addDefine(b, &flags, user.items, "MI_SECURE", "4"),
        2 => addDefine(b, &flags, user.items, "MI_SECURE", "2"),
        1 => addDefine(b, &flags, user.items, "MI_SECURE", "1"),
        else => {}, // the defaults in `types.h` apply
    }

    if (is_override and !is_windows) {
        addDefine(b, &flags, user.items, "MI_MALLOC_OVERRIDE", "1");
        if (is_apple) {
            addDefine(b, &flags, user.items, "MI_OSX_ZONE", "1");
            addDefine(b, &flags, user.items, "MI_OSX_INTERPOSE", "1");
        }
    }
    if (no_thp and (t.os.tag == .linux or t.abi.isAndroid())) {
        addDefine(b, &flags, user.items, "MI_DEFAULT_ALLOW_THP", "0");
    }
    if (win_direct_tls and is_windows) {
        addDefine(b, &flags, user.items, "MI_WIN_DIRECT_TLS", "1");
    }
    if (is_musl) {
        addDefine(b, &flags, user.items, "MI_LIBC_MUSL", "1");
    }
    // Zig never uses the C++ `new` API, so don't define or reference `std::get_new_handler`
    addDefine(b, &flags, user.items, "MI_NO_CXX_NEW_HANDLER", "1");

    if (env_prefix) |prefix| {
        if (!validEnvPrefix(prefix)) {
            std.debug.panic("the environment prefix must be an identifier of at most 16 characters (found \"{s}\")", .{prefix});
        }
        if (!isUserDefine(user.items, "MI_ENV_PREFIX")) {
            tryAppend(b, &flags, b.fmt("-DMI_ENV_PREFIX=\"{s}\"", .{prefix}));
        }
    }

    // user defines last, so they take precedence on the compiler command line
    // (a later definition of the same name wins, e.g. `-Ddefines` over `MIMALLOC_DEFINES`)
    for (user.items, 0..) |d, index| {
        var overridden = false;
        for (user.items[index + 1 ..]) |later| {
            if (std.mem.eql(u8, later.name, d.name)) {
                overridden = true;
                break;
            }
        }
        if (overridden) continue;
        if (d.value) |value| {
            tryAppend(b, &flags, b.fmt("-D{s}={s}", .{ d.name, value }));
        } else {
            tryAppend(b, &flags, b.fmt("-D{s}", .{d.name}));
        }
    }

    // compiler flags (as in CMakeLists.txt and the Rust build script)
    const gnu_like = !(is_windows and !t.abi.isGnu());
    if (gnu_like) {
        tryAppend(b, &flags, "-fvisibility=hidden");
        tryAppend(b, &flags, "-Wno-unknown-pragmas");
        tryAppend(b, &flags, "-Wno-static-in-inline");
        if (t.os.tag != .haiku) {
            const tls = if (local_dynamic_tls or is_musl) "local-dynamic" else "initial-exec";
            tryAppend(b, &flags, b.fmt("-ftls-model={s}", .{tls}));
        }
    }
    if (is_override and !is_windows) {
        tryAppend(b, &flags, "-fno-builtin-malloc");
    }

    // architecture specific optimizations
    if (t.cpu.arch == .x86_64) {
        const implied = std.Target.x86.featureSetHasAll(t.cpu.features, .{ .avx2, .bmi, .bmi2, .lzcnt });
        if (opt_arch or implied) {
            tryAppend(b, &flags, "-march=haswell");
            tryAppend(b, &flags, "-mavx2");
        }
    } else if (t.cpu.arch == .aarch64) {
        if (is_apple) {
            const implied = std.Target.aarch64.featureSetHasAll(t.cpu.features, .{ .lse, .rcpc });
            if (opt_arch or implied) {
                tryAppend(b, &flags, "-march=armv8.3-a");
            }
        } else {
            if (opt_arch or std.Target.aarch64.featureSetHas(t.cpu.features, .lse)) {
                tryAppend(b, &flags, "-march=armv8.1-a");
            }
        }
    }

    // ------------------------------------------------------------------
    // The `mimalloc` module: safe Zig bindings with the C sources attached.
    // Importing the module compiles and links the C library as well.
    // ------------------------------------------------------------------
    const mod = b.addModule("mimalloc", .{
        .root_source_file = b.path("src/mimalloc.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    mod.addIncludePath(src_dir.path(b, "include"));
    mod.addCSourceFile(.{
        .file = src_dir.path(b, "src/static.c"),
        .flags = flags.items,
    });

    // system libraries
    if (is_windows) {
        for ([_][]const u8{ "psapi", "shell32", "user32", "advapi32", "bcrypt" }) |lib| {
            mod.linkSystemLibrary(lib, .{ .use_pkg_config = .no });
        }
    } else if (t.os.tag == .linux and (t.cpu.arch == .arm or t.cpu.arch == .riscv32)) {
        const atomic_lib = b.option([]const u8, "atomic-lib", "Atomics library to link on 32-bit arm/riscv (default: atomic)") orelse "atomic";
        if (atomic_lib.len > 0) {
            mod.linkSystemLibrary(atomic_lib, .{ .use_pkg_config = .no });
        }
    }

    // ------------------------------------------------------------------
    // Tests
    // ------------------------------------------------------------------
    // The test suite must know the effective build configuration, including
    // defines passed through `MIMALLOC_DEFINES` (as done by CMake).
    var effective_secure = secure;
    if (userDefineValue(user.items, "MI_SECURE")) |value| {
        effective_secure = std.fmt.parseInt(u8, value, 10) catch parseSecure(value);
    }
    var effective_mte = mte;
    if (userDefineValue(user.items, "MI_MTE")) |value| effective_mte = !std.mem.eql(u8, value, "0");
    var effective_pac = pac;
    if (userDefineValue(user.items, "MI_PAC")) |value| effective_pac = !std.mem.eql(u8, value, "0");

    const options = b.addOptions();
    options.addOption(u8, "secure_level", effective_secure);
    options.addOption(bool, "mte", effective_mte);
    options.addOption(bool, "pac", effective_pac);

    const test_mod = b.createModule(.{
        .root_source_file = b.path("tests/root.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "mimalloc", .module = mod },
            .{ .name = "build_options", .module = options.createModule() },
        },
    });

    const tests = b.addTest(.{ .root_module = test_mod });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the test suite");
    test_step.dependOn(&run_tests.step);

    // ------------------------------------------------------------------
    // Benchmark: mimalloc versus the Zig standard allocators
    // ------------------------------------------------------------------
    const bench_exe = b.addExecutable(.{
        .name = "mimalloc-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("bench/main.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
            .imports = &.{.{ .name = "mimalloc", .module = mod }},
        }),
    });
    const run_bench = b.addRunArtifact(bench_exe);
    run_bench.addPassthruArgs();
    const bench_step = b.step("bench", "Run the allocator benchmarks (use -Doptimize=ReleaseFast)");
    bench_step.dependOn(&run_bench.step);
}

fn env(b: *std.Build, name: []const u8) ?[]const u8 {
    return b.graph.environ_map.get(name);
}

// Relative source directories are resolved against the package build root;
// absolute ones are used as-is.
fn sourceDir(b: *std.Build, dir: []const u8) std.Build.LazyPath {
    return if (std.fs.path.isAbsolute(dir)) b.graph.cwdRelativePath(dir) else b.path(dir);
}

fn tryAppend(b: *std.Build, list: *std.ArrayList([]const u8), item: []const u8) void {
    list.append(b.allocator, item) catch @panic("OOM");
}

fn appendDefines(b: *std.Build, list: *std.ArrayList(Define), spec: []const u8) void {
    var it = std.mem.tokenizeAny(u8, spec, " ,\t\n\r");
    while (it.next()) |token| {
        if (std.mem.indexOfScalar(u8, token, '=')) |i| {
            list.append(b.allocator, .{ .name = token[0..i], .value = token[i + 1 ..] }) catch @panic("OOM");
        } else {
            list.append(b.allocator, .{ .name = token, .value = null }) catch @panic("OOM");
        }
    }
}

fn isUserDefine(user: []const Define, name: []const u8) bool {
    for (user) |d| {
        if (std.mem.eql(u8, d.name, name)) return true;
    }
    return false;
}

fn userDefineValue(user: []const Define, name: []const u8) ?[]const u8 {
    var index = user.len;
    while (index > 0) {
        index -= 1;
        if (std.mem.eql(u8, user[index].name, name)) return user[index].value orelse "1";
    }
    return null;
}

fn addDefine(
    b: *std.Build,
    flags: *std.ArrayList([]const u8),
    user: []const Define,
    name: []const u8,
    value: []const u8,
) void {
    if (isUserDefine(user, name)) return;
    tryAppend(b, flags, b.fmt("-D{s}={s}", .{ name, value }));
}

fn parseSecure(value: []const u8) u8 {
    if (std.ascii.eqlIgnoreCase(value, "off") or std.mem.eql(u8, value, "0") or std.ascii.eqlIgnoreCase(value, "false")) return 0;
    if (std.ascii.eqlIgnoreCase(value, "basic") or std.mem.eql(u8, value, "1")) return 1;
    if (std.ascii.eqlIgnoreCase(value, "checked") or std.mem.eql(u8, value, "2")) return 2;
    if (std.ascii.eqlIgnoreCase(value, "full") or std.ascii.eqlIgnoreCase(value, "on") or std.ascii.eqlIgnoreCase(value, "true") or std.mem.eql(u8, value, "4")) return 4;
    std.debug.panic("invalid `-Dsecure` value \"{s}\" (expected off, basic, checked, or full)", .{value});
}

fn validEnvPrefix(prefix: []const u8) bool {
    if (prefix.len == 0 or prefix.len > 16) return false;
    if (!std.ascii.isAlphabetic(prefix[0])) return false;
    for (prefix[1..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    }
    return true;
}
