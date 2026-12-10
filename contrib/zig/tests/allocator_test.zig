// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");
const mimalloc = @import("mimalloc");
const sys = mimalloc.sys;

const sizes = [_]usize{ 1, 7, 8, 15, 16, 24, 40, 100, 512, 1000, 1024, 1025, 4000, 8192, 65536, 1 << 20 };

fn fill(p: [*]u8, len: usize, seed: usize) void {
    for (0..len) |i| p[i] = @truncate(i ^ seed);
}

fn check(p: [*]const u8, len: usize, seed: usize) void {
    for (0..len) |i| std.debug.assert(p[i] == @as(u8, @truncate(i ^ seed)));
}

test "alloc aligned" {
    const a = mimalloc.allocator;
    inline for (0..23) |i| {
        const alignment: std.mem.Alignment = comptime @fromBackingInt(@intCast(i));
        for (sizes) |size| {
            const mem = a.alignedAlloc(u8, alignment, size) catch @panic("out of memory");
            defer a.free(mem);
            try std.testing.expectEqual(@as(usize, 0), @intFromPtr(mem.ptr) % alignment.toByteUnits());
            try std.testing.expect(mimalloc.usableSize(mem.ptr) >= size);
            const len = @min(size, 4096);
            fill(mem.ptr, len, size);
            check(mem.ptr, len, size);
        }
    }
}

test "collect and reuse" {
    const a = mimalloc.allocator;
    var i: usize = 0;
    while (i < 1000) : (i += 1) {
        const mem = try a.alloc(u8, 100 + (i % 100));
        @memset(mem, 0xff);
        a.free(mem);
    }
    mimalloc.collect(false);
}

test "realloc aligned" {
    const a = mimalloc.allocator;
    inline for (0..14) |i| {
        const alignment: std.mem.Alignment = comptime @fromBackingInt(@intCast(i));
        const step: usize = 1 << i;
        for ([_]usize{ 1, 8, 100, 1024, 4000 }) |size| {
            for ([_]usize{ 1, size / 2 + 1, size, size + 1, 2 * size, 4096, 100_000 }) |new_size| {
                const mem = a.alignedAlloc(u8, alignment, size) catch @panic("out of memory");
                const seed = size;
                fill(mem.ptr, @min(size, 4096), seed);
                const resized = a.realloc(mem, new_size) catch @panic("out of memory");
                defer a.free(resized);
                try std.testing.expectEqual(@as(usize, 0), @intFromPtr(resized.ptr) % step);
                check(resized.ptr, @min(@min(size, new_size), 4096), seed);
            }
        }
    }
}

test "alloc zeroed via heap" {
    var heap = try mimalloc.Heap.new();
    defer heap.deinit();
    inline for (0..14) |i| {
        const alignment: std.mem.Alignment = comptime @fromBackingInt(@intCast(i));
        for (sizes) |size| {
            const mem = heap.allocZeroed(size, alignment) orelse @panic("out of memory");
            var j: usize = 0;
            while (j < size) : (j += 1) {
                try std.testing.expectEqual(@as(u8, 0), mem[j]);
            }
            heap.free(@ptrCast(mem), size, alignment);
        }
    }
}

test "collections" {
    const a = mimalloc.allocator;
    var list: std.ArrayList(u64) = .empty;
    defer list.deinit(a);
    var i: u64 = 0;
    while (i < 100_000) : (i += 1) {
        try list.append(a, i);
    }
    try std.testing.expectEqual(@as(usize, 100_000), list.items.len);
    var sum: u64 = 0;
    for (list.items) |v| sum += v;
    try std.testing.expectEqual(@as(u64, 99_999 * 100_000 / 2), sum);

    var gop = std.StringHashMap(u32).init(a);
    defer gop.deinit();
    try gop.put("mimalloc", 1);
    try std.testing.expectEqual(@as(?u32, 1), gop.get("mimalloc"));
}

test "block is a mimalloc block" {
    const a = mimalloc.allocator;
    const mem = try a.alignedAlloc(u8, .@"64", 1024);
    defer a.free(mem);
    try std.testing.expect(sys.mi_any_heap_contains(mem.ptr));
}

// alignment above the size but at most 16 (as in mimalloc_rust issue #87)
test "small over aligned" {
    const A16 = struct {
        data: u8 align(16),
    };
    const A32 = struct {
        data: [24]u8 align(32),
    };
    const a = mimalloc.allocator;
    var i: usize = 0;
    while (i < 1000) : (i += 1) {
        const p16 = try a.create(A16);
        try std.testing.expectEqual(@as(usize, 0), @intFromPtr(p16) % 16);
        const p32 = try a.create(A32);
        try std.testing.expectEqual(@as(usize, 0), @intFromPtr(p32) % 32);
        a.destroy(p16);
        a.destroy(p32);
    }
}

// blocks allocated in one thread are freed in another
test "cross thread free" {
    const Alloc = struct {
        fn run(tid: u8, out: *std.ArrayList([]u8)) void {
            const a = mimalloc.allocator;
            var round: usize = 0;
            while (round < 20) : (round += 1) {
                var i: usize = 0;
                while (i < 100) : (i += 1) {
                    const len = (i * 7 + round) % 3000;
                    const mem = a.alloc(u8, len) catch @panic("out of memory");
                    @memset(mem, tid);
                    out.append(std.heap.page_allocator, mem) catch @panic("out of memory");
                }
            }
        }
    };

    var blocks: [8]std.ArrayList([]u8) = undefined;
    var threads: [8]std.Thread = undefined;
    for (&blocks, 0..) |*list, t| {
        list.* = .empty;
        threads[t] = try std.Thread.spawn(.{}, Alloc.run, .{ @as(u8, @intCast(t)), list });
    }
    for (threads) |th| th.join();

    const a = mimalloc.allocator;
    var total: usize = 0;
    for (&blocks) |*list| {
        total += list.items.len;
        for (list.items) |mem| {
            a.free(mem);
        }
        list.deinit(std.heap.page_allocator);
    }
    try std.testing.expectEqual(@as(usize, 8 * 20 * 100), total);
}
