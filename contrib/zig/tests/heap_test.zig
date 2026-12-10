// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");
const mimalloc = @import("mimalloc");
const sys = mimalloc.sys;

const Heap = mimalloc.Heap;

const shared_alignment: std.mem.Alignment = .@"16";
const shared_size = 48;

test "heap alloc" {
    var heap = try Heap.new();
    defer heap.deinit();
    const a = heap.allocator();
    inline for ([_]usize{ 1, 8, 16, 64, 4096, 65536 }) |align_bytes| {
        const alignment = comptime std.mem.Alignment.fromByteUnits(align_bytes);
        const step = alignment.toByteUnits();
        for ([_]usize{ 1, 8, 24, 1024, 1025, 100_000, 1 << 20 }) |size| {
            const mem = a.alignedAlloc(u8, alignment, size) catch @panic("out of memory");
            try std.testing.expectEqual(@as(usize, 0), @intFromPtr(mem.ptr) % step);
            try std.testing.expect(heap.contains(mem.ptr));
            @memset(mem, 1);
            const resized = a.realloc(mem, 2 * size) catch @panic("out of memory");
            defer a.free(resized);
            try std.testing.expectEqual(@as(usize, 0), @intFromPtr(resized.ptr) % step);
            try std.testing.expect(heap.contains(resized.ptr));
            for (resized[0..size]) |v| try std.testing.expectEqual(@as(u8, 1), v);

            const z = heap.allocZeroed(size, alignment) orelse @panic("out of memory");
            defer heap.free(@ptrCast(z), size, alignment);
            for (z[0..size]) |v| try std.testing.expectEqual(@as(u8, 0), v);
        }
    }
    heap.collect(true);
}

test "heap contains" {
    var a_heap = try Heap.new();
    defer a_heap.deinit();
    var b_heap = try Heap.new();
    defer b_heap.deinit();
    const size = 8;
    const mem = a_heap.alloc(size, .@"8") orelse @panic("out of memory");
    try std.testing.expect(a_heap.contains(mem));
    try std.testing.expect(!b_heap.contains(mem));
    try std.testing.expectEqual(a_heap.raw, sys.mi_heap_of(mem));
    a_heap.free(@ptrCast(mem), size, .@"8");
}

test "heap drop keeps live blocks" {
    const alignment: std.mem.Alignment = .@"32";
    const size = 256;
    var heap = try Heap.new();
    const a = heap.allocator();
    var blocks: [1000][]u8 = undefined;
    for (&blocks, 0..) |*block, i| {
        const mem = a.alignedAlloc(u8, alignment, size) catch @panic("out of memory");
        @memset(mem, @truncate(i));
        block.* = mem;
    }
    heap.deinit();
    for (blocks, 0..) |mem, i| {
        try std.testing.expect(sys.mi_any_heap_contains(mem.ptr));
        for (mem) |v| try std.testing.expectEqual(@as(u8, @truncate(i)), v);
        sys.mi_free(mem.ptr);
    }
}

test "heap destroy" {
    var heap = try Heap.new();
    const a = heap.allocator();
    for ([_]usize{ 16, 1000, 100_000 }) |size| {
        var i: usize = 0;
        while (i < 100) : (i += 1) {
            const mem = try a.alloc(u8, size);
            @memset(mem, 1);
        }
    }
    heap.destroy();
}

test "heap shared between threads" {
    var heap = try Heap.new();
    defer heap.deinit();

    const Worker = struct {
        fn alloc(heap_ptr: *Heap, tid: u8, out: *std.ArrayList([]u8)) void {
            const a = heap_ptr.allocator();
            var i: usize = 0;
            while (i < 2000) : (i += 1) {
                const mem = a.alignedAlloc(u8, shared_alignment, shared_size) catch @panic("out of memory");
                @memset(mem, tid);
                out.append(std.heap.page_allocator, mem) catch @panic("out of memory");
            }
        }
    };

    var blocks: [8]std.ArrayList([]u8) = undefined;
    var threads: [8]std.Thread = undefined;
    for (&blocks, 0..) |*list, t| {
        list.* = .empty;
        threads[t] = try std.Thread.spawn(.{}, Worker.alloc, .{ &heap, @as(u8, @intCast(t)), list });
    }
    for (threads) |th| th.join();

    // free all blocks from threads other than the ones that allocated them
    const a = heap.allocator();
    for (&blocks, 0..) |*list, t| {
        for (list.items) |mem| {
            try std.testing.expect(heap.contains(mem.ptr));
            for (mem) |v| try std.testing.expectEqual(@as(u8, @truncate(t)), v);
            a.free(mem);
        }
        list.deinit(std.heap.page_allocator);
    }
}

test "heap stats" {
    var heap = try Heap.new();
    defer heap.deinit();
    const mem = heap.alloc(100, .@"8") orelse @panic("out of memory");
    defer heap.free(@ptrCast(mem), 100, .@"8");
    const json = heap.statsJson() orelse @panic("no stats");
    defer json.deinit();
    try std.testing.expect(std.mem.indexOf(u8, json.slice(), "\"mimalloc_version\"") != null);
}

test "rezalloc sized" {
    const zero = struct {
        fn check(p: [*]u8, from: usize, to: usize) bool {
            for (from..to) |i| if (p[i] != 0) return false;
            return true;
        }
        fn filled(p: [*]u8, len: usize, value: u8) bool {
            for (0..len) |i| if (p[i] != value) return false;
            return true;
        }
    };

    const p = sys.mi_malloc(10) orelse @panic("out of memory");
    const p8: [*]u8 = @ptrCast(p);
    @memset(p8[0..10], 0xff);
    const q = sys.mi_rezalloc(p, 10, 1000) orelse @panic("out of memory");
    const q8: [*]u8 = @ptrCast(q);
    try std.testing.expect(zero.filled(q8, 10, 0xff) and zero.check(q8, 10, 1000));

    const theap = sys.mi_theap_get_default() orelse @panic("no default theap");
    const r = sys.mi_theap_rezalloc(theap, q, 500, 2000) orelse @panic("out of memory");
    const r8: [*]u8 = @ptrCast(r);
    try std.testing.expect(zero.check(r8, 500, 2000));
    sys.mi_free(r);

    var heap = try Heap.new();
    defer heap.deinit();
    const s = sys.mi_heap_malloc(heap.raw, 40) orelse @panic("out of memory");
    const s8: [*]u8 = @ptrCast(s);
    @memset(s8[0..40], 0xff);
    const t = sys.mi_heap_recalloc_aligned(heap.raw, s, 5, 50, 8, 64) orelse @panic("out of memory");
    const t8: [*]u8 = @ptrCast(t);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(t8) % 64);
    try std.testing.expect(zero.filled(t8, 40, 0xff) and zero.check(t8, 40, 400));
    sys.mi_free(t);
}
