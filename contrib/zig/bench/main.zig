// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

//! Allocator benchmark: mimalloc versus the Zig standard library allocators.
//!
//! Run with:
//!   zig build bench -Doptimize=ReleaseFast
//!
//! The reported `ns/op` is the best of several runs (lower is better) and
//! `MiB/s` is the total allocated bytes per second. Small workloads are scaled
//! down for `page_allocator` since it performs a syscall per allocation.

const std = @import("std");
const builtin = @import("builtin");
const mimalloc = @import("mimalloc");

const Allocator = std.mem.Allocator;

const max_ops: usize = 2_000_000;
const max_batch: usize = 1024;
const parallel_threads: usize = 4;
const repeats: usize = 3;

const Alloc = struct {
    name: []const u8,
    allocator: Allocator,
    scale_num: usize = 1,
    scale_den: usize = 1,
};

const Kind = enum { alloc_free, batch, realloc, parallel };

const Workload = struct {
    name: []const u8,
    kind: Kind,
    base_ops: usize,
    size_min: usize,
    size_max: usize,
    batch: usize = 0,
    run: *const fn (Allocator, []const usize, [][]u8) void,
};

const workloads = [_]Workload{
    .{ .name = "alloc/free 1..128 B", .kind = .alloc_free, .base_ops = 2_000_000, .size_min = 1, .size_max = 128, .run = &runAllocFree },
    .{ .name = "alloc/free 128..4K B", .kind = .alloc_free, .base_ops = 500_000, .size_min = 128, .size_max = 4096, .run = &runAllocFree },
    .{ .name = "alloc/free 4K..256K B", .kind = .alloc_free, .base_ops = 64_000, .size_min = 4096, .size_max = 262_144, .run = &runAllocFree },
    .{ .name = "alloc/free 256K..16M B", .kind = .alloc_free, .base_ops = 2_000, .size_min = 256 * 1024, .size_max = 16 * 1024 * 1024, .run = &runAllocFree },
    .{ .name = "vector 16 MiB (fill)", .kind = .alloc_free, .base_ops = 16, .size_min = 16 * 1024 * 1024, .size_max = 16 * 1024 * 1024, .run = &runVector },
    .{ .name = "batch churn 8..512 B", .kind = .batch, .base_ops = 200 * 512, .size_min = 8, .size_max = 512, .batch = 512, .run = &runBatch },
    .{ .name = "realloc grow 64 B..64K", .kind = .realloc, .base_ops = 20_000, .size_min = 0, .size_max = 0, .run = &runRealloc },
    .{ .name = "4 threads alloc/free", .kind = .parallel, .base_ops = 1_000_000, .size_min = 1, .size_max = 128, .run = &runParallel },
};

const allocators = [_]Alloc{
    .{ .name = "mimalloc", .allocator = mimalloc.allocator },
    .{ .name = "smp_allocator", .allocator = std.heap.smp_allocator },
    .{ .name = "c_allocator", .allocator = std.heap.c_allocator },
    // page_allocator performs a syscall per allocation: scale the workloads down
    .{ .name = "page_allocator", .allocator = std.heap.page_allocator, .scale_num = 1, .scale_den = 32 },
};

const Measurement = struct {
    ops: usize,
    bytes: usize,
    ns: u128,
};

pub fn main(init: std.process.Init) !void {
    if (!std.mem.eql(u8, @tagName(builtin.mode), "fast")) {
        std.debug.print(
            "warning: build with -Doptimize=ReleaseFast for meaningful results (current: {s})\n\n",
            .{@tagName(builtin.mode)},
        );
    }

    const page = std.heap.page_allocator;
    const sizes = try page.alloc(usize, max_ops);
    defer page.free(sizes);
    const scratch = try page.alloc([]u8, max_batch);
    defer page.free(scratch);

    std.debug.print("{s:<20} {s:<24} {s:>10} {s:>10} {s:>10}\n", .{ "allocator", "workload", "ops", "ns/op", "MiB/s" });
    std.debug.print("{s:-<20} {s:-<24} {s:->10} {s:->10} {s:->10}\n", .{ "", "", "", "", "" });

    for (workloads) |workload| {
        for (allocators) |entry| {
            const m = measure(init.io, workload, entry, sizes, scratch);
            const ns_per_op = @as(f64, @floatFromInt(m.ns)) / @as(f64, @floatFromInt(m.ops));
            const ns_f = @as(f64, @floatFromInt(m.ns));
            const mib = @as(f64, @floatFromInt(m.bytes)) / @as(f64, @floatFromInt(1 << 20));
            const mib_per_s = mib / (ns_f / @as(f64, std.time.ns_per_s));
            std.debug.print("{s:<20} {s:<24} {d:>10} {d:>10.2} {d:>10.1}\n", .{
                entry.name, workload.name, m.ops, ns_per_op, mib_per_s,
            });
        }
    }

    std.debug.print("\nns/op: best of {d} runs, lower is better. MiB/s: allocated bytes per second.\n", .{repeats});
    if (builtin.link_libc) {
        std.debug.print("c_allocator is the system malloc; it is mimalloc itself when built with -Doverride=true.\n", .{});
    }
}

fn measure(io: std.Io, workload: Workload, entry: Alloc, sizes_buf: []usize, scratch: [][]u8) Measurement {
    var n = workload.base_ops * entry.scale_num / entry.scale_den;
    n = @max(n, 1);
    if (workload.kind == .batch) {
        n = @max(n / workload.batch, 1) * workload.batch;
    }
    n = @min(n, sizes_buf.len);
    const sizes = sizes_buf[0..n];

    if (workload.size_max > 0) {
        fillSizes(sizes, workload.size_min, workload.size_max);
    }

    const use_scratch: [][]u8 = if (workload.kind == .batch)
        scratch[0..@min(workload.batch, scratch.len)]
    else
        scratch[0..0];

    // warm up caches and page mappings once
    workload.run(entry.allocator, sizes, use_scratch);

    var best: u128 = std.math.maxInt(u128);
    for (0..repeats) |_| {
        const start = std.Io.Timestamp.now(io, .awake);
        workload.run(entry.allocator, sizes, use_scratch);
        const end = std.Io.Timestamp.now(io, .awake);
        const elapsed: u128 = @intCast(end.nanoseconds - start.nanoseconds);
        best = @min(best, elapsed);
    }

    const profile = reallocProfile();
    const ops: usize = switch (workload.kind) {
        .realloc => n * profile.steps,
        else => n,
    };
    const bytes: usize = switch (workload.kind) {
        .realloc => n * profile.total,
        else => sumSizes(sizes),
    };
    return .{ .ops = ops, .bytes = bytes, .ns = best };
}

fn fillSizes(sizes: []usize, min: usize, max: usize) void {
    var prng = std.Random.DefaultPrng.init(0x6d696d616c6c6f63);
    const rand = prng.random();
    for (sizes) |*size| {
        size.* = min + rand.intRangeLessThan(usize, 0, max - min + 1);
    }
}

fn sumSizes(sizes: []const usize) usize {
    var total: usize = 0;
    for (sizes) |size| total += size;
    return total;
}

inline fn touch(p: []u8) void {
    p[0] = 1;
    p[p.len - 1] = 2;
    std.mem.doNotOptimizeAway(p[0]);
}

fn runAllocFree(allocator: Allocator, sizes: []const usize, scratch: [][]u8) void {
    _ = scratch;
    for (sizes) |size| {
        const p = allocator.alloc(u8, size) catch @panic("out of memory");
        touch(p);
        allocator.free(p);
    }
}

// A pre-created vector: one allocation of the full capacity, then fill it and
// free it, as when loading a large history of bars.
fn runVector(allocator: Allocator, sizes: []const usize, scratch: [][]u8) void {
    _ = scratch;
    for (sizes) |size| {
        const p = allocator.alloc(u8, size) catch @panic("out of memory");
        @memset(p, 0xa5);
        std.mem.doNotOptimizeAway(p[0]);
        allocator.free(p);
    }
}

fn runBatch(allocator: Allocator, sizes: []const usize, scratch: [][]u8) void {
    const batch = scratch.len;
    if (batch == 0) return;
    var i: usize = 0;
    while (i + batch <= sizes.len) : (i += batch) {
        for (0..batch) |j| {
            const p = allocator.alloc(u8, sizes[i + j]) catch @panic("out of memory");
            touch(p);
            scratch[j] = p;
        }
        for (scratch) |p| allocator.free(p);
    }
}

fn runRealloc(allocator: Allocator, sizes: []const usize, scratch: [][]u8) void {
    _ = scratch;
    for (sizes) |_| {
        var size: usize = 64;
        var p = allocator.alloc(u8, size) catch @panic("out of memory");
        touch(p);
        while (size < 65536) {
            const new_size = size + size / 2 + 1;
            p = allocator.realloc(p, new_size) catch @panic("out of memory");
            touch(p);
            size = new_size;
        }
        allocator.free(p);
    }
}

const Worker = struct {
    fn run(allocator: Allocator, sizes: []const usize) void {
        for (sizes) |size| {
            const p = allocator.alloc(u8, size) catch @panic("out of memory");
            touch(p);
            allocator.free(p);
        }
    }
};

fn runParallel(allocator: Allocator, sizes: []const usize, scratch: [][]u8) void {
    _ = scratch;
    var threads: [parallel_threads]std.Thread = undefined;
    const chunk = sizes.len / parallel_threads;
    for (0..parallel_threads) |t| {
        const slice = if (t + 1 == parallel_threads)
            sizes[t * chunk ..]
        else
            sizes[t * chunk .. (t + 1) * chunk];
        threads[t] = std.Thread.spawn(.{}, Worker.run, .{ allocator, slice }) catch @panic("unable to spawn thread");
    }
    for (threads) |thread| thread.join();
}

fn reallocProfile() struct { steps: usize, total: usize } {
    var size: usize = 64;
    var steps: usize = 0;
    var total: usize = 0;
    while (size < 65536) {
        steps += 1;
        total += size;
        size = size + size / 2 + 1;
    }
    return .{ .steps = steps, .total = total };
}
