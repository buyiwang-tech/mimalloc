// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");
const mimalloc = @import("mimalloc");
const sys = mimalloc.sys;

test "version and sizes" {
    try std.testing.expectEqual(@as(u32, @intCast(sys.MI_MALLOC_VERSION)), mimalloc.version());
    try std.testing.expect(mimalloc.goodSize(100) >= 100);
    try std.testing.expectEqual(@as(usize, 0), mimalloc.usableSize(null));
}

test "options" {
    const max = mimalloc.optionGet(sys.mi_option_max_warnings);
    mimalloc.optionSet(sys.mi_option_max_warnings, max + 1);
    try std.testing.expectEqual(max + 1, mimalloc.optionGet(sys.mi_option_max_warnings));
    mimalloc.optionSet(sys.mi_option_max_warnings, max);

    try std.testing.expectEqual(
        @as(usize, @intCast(mimalloc.optionGet(sys.mi_option_arena_reserve))) * 1024,
        sys.mi_option_get_size(sys.mi_option_arena_reserve),
    );
}

test "stats" {
    const a = mimalloc.allocator;
    const mem = try a.alloc(u8, 100_000);
    @memset(mem, 1);
    mimalloc.collect(false);
    const json = mimalloc.statsJson() orelse @panic("no stats");
    defer json.deinit();
    const s = std.mem.trim(u8, json.slice(), " \t\r\n");
    try std.testing.expect(s.len >= 2 and s[0] == '{' and s[s.len - 1] == '}');
    try std.testing.expect(std.mem.indexOf(u8, s, "\"mimalloc_version\"") != null);
    a.free(mem);
}

test "collect force" {
    const a = mimalloc.allocator;
    var mems: [100][]u8 = undefined;
    for (&mems) |*m| m.* = try a.alloc(u8, 4096);
    for (mems) |m| a.free(m);
    mimalloc.collect(true);
}
