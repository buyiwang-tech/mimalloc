// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");
const mimalloc = @import("mimalloc");
const build_options = @import("build_options");

const Arena = mimalloc.Arena;
const Heap = mimalloc.Heap;

const mib: usize = 1 << 20;

// The effective security level, matching the mimalloc defaults: `mte` and `pac`
// default to `MI_SECURE=2` in `types.h`.
fn effectiveSecure() u8 {
    if (build_options.secure_level != 0) return build_options.secure_level;
    if (build_options.mte or build_options.pac) return 2;
    return 0;
}

// Pinned arenas are rejected when guard pages are used (secure mode).
fn expectPinned(arena: ?Arena) !?Arena {
    if (effectiveSecure() > 0) {
        try std.testing.expect(arena == null);
        return null;
    }
    try std.testing.expect(arena != null);
    return arena;
}

fn areaContains(arena: Arena, p: *const anyopaque, size: usize) bool {
    const area = arena.area();
    const start = @intFromPtr(area.ptr);
    const addr = @intFromPtr(p);
    // ignore a memory tag in the top byte (with the `mte` option)
    const tagged = if (@import("builtin").cpu.arch == .aarch64) addr & ((1 << 56) - 1) else addr;
    return tagged >= start and tagged + size <= start + area.len;
}

fn checkHeapUsesArena(heap: *Heap, arena: Arena) !void {
    for ([_]usize{ 8, 100, 1024, 10_000, 100_000, mib }) |size| {
        const mem = heap.alloc(size, .@"8") orelse @panic("out of memory");
        try std.testing.expect(arena.contains(@ptrCast(mem)));
        try std.testing.expect(areaContains(arena, @ptrCast(mem), size));
        @memset(mem[0..size], 1);
        heap.free(@ptrCast(mem), size, .@"8");
    }
}

// size of memory at an unaligned address that is always large enough for an arena
fn unalignedArenaSize() usize {
    return @max(Arena.minSize(), Arena.minAlignment()) + Arena.minAlignment();
}

test "reserve from os arena" {
    const arena = Arena.reserveFromOs(Arena.minSize(), .{ .exclusive = true }) orelse @panic("unable to reserve arena");
    try std.testing.expectEqual(Arena.minSize(), arena.area().len);

    var heap = try Heap.newInArena(arena);
    defer heap.deinit();
    try checkHeapUsesArena(&heap, arena);

    // the heap honors the layout alignment and allocates in the arena
    const mem = heap.alloc(64, std.mem.Alignment.fromByteUnits(4096)) orelse @panic("out of memory");
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(mem) % 4096);
    try std.testing.expect(arena.contains(@ptrCast(mem)));
    heap.free(@ptrCast(mem), 64, std.mem.Alignment.fromByteUnits(4096));

    // other heaps never allocate in an exclusive arena
    const g = try mimalloc.allocator.alignedAlloc(u8, .@"8", 8);
    defer mimalloc.allocator.free(g);
    try std.testing.expect(!arena.contains(@ptrCast(g.ptr)));
}

test "too small memory is rejected" {
    const memory = try std.heap.page_allocator.alloc(u8, mib);
    defer std.heap.page_allocator.free(memory);
    try std.testing.expect(Arena.fromStaticMemory(memory, false) == null);
}

test "from static memory unaligned" {
    // The arena outlives the test and is never removed, so the backing memory
    // must live for the rest of the process: deliberately leak it.
    const memory = std.heap.page_allocator.alloc(u8, unalignedArenaSize()) catch @panic("out of memory");
    const arena = (try expectPinned(Arena.fromStaticMemory(memory, true))) orelse return;

    const area = arena.area();
    try std.testing.expect(@intFromPtr(area.ptr) >= @intFromPtr(memory.ptr));
    try std.testing.expect(@intFromPtr(area.ptr) + area.len <= @intFromPtr(memory.ptr) + memory.len);

    var heap = try Heap.newInArena(arena);
    defer heap.deinit();
    try checkHeapUsesArena(&heap, arena);
}
