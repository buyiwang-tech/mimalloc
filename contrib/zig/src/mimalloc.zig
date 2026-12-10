// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.
//
// Modeled after the Rust bindings in `contrib/rust` (MIT licensed).

//! Zig bindings for [mimalloc](https://github.com/microsoft/mimalloc), a fast
//! general purpose allocator.
//!
//! Use [`allocator`] wherever you would use `std.heap.c_allocator`:
//!
//! ```zig
//! const mimalloc = @import("mimalloc");
//!
//! var list: std.ArrayList(u8) = .empty;
//! defer list.deinit(mimalloc.allocator);
//! ```
//!
//! First-class heaps are available as [`Heap`], arenas as [`Arena`], and the raw
//! C API is re-exported as [`sys`].

const std = @import("std");

pub const sys = @import("sys.zig");

/// As `MI_MAX_ALIGN_SIZE`: the alignment for which `mi_malloc` is guaranteed to
/// return a suitably aligned block. Larger alignments use the aligned API.
pub const max_align_size: usize = 16;

/// As `MI_SMALL_SIZE_MAX`.
pub const small_size_max: usize = sys.MI_SMALL_SIZE_MAX;

/// The size for which a plain allocation returns an `align`-aligned block, or
/// `null` when the aligned API is needed.
inline fn mallocAlignedSize(len: usize, align_bytes: usize) ?usize {
    if (align_bytes > max_align_size) return null;
    return if (len < align_bytes) align_bytes else len;
}

/// As `_mi_wsize_from_size`.
inline fn wsizeFromSize(size: usize) usize {
    return (size + @sizeOf(usize) - 1) / @sizeOf(usize);
}

/// As `mi_free_csize_aligned_nonnull`: blocks of at most `MI_SMALL_SIZE_MAX`
/// are always in small pages.
inline fn freeSized(ptr: ?*anyopaque, len: usize, align_bytes: usize) void {
    if (ptr) |p| {
        if (align_bytes <= len and len <= small_size_max) {
            sys.mi_free_small_nonnull(p);
        } else {
            sys.mi_free(p);
        }
    }
}

inline fn reallocAligned(ptr: ?*anyopaque, align_bytes: usize, new_len: usize) ?*anyopaque {
    return if (mallocAlignedSize(new_len, align_bytes)) |size|
        sys.mi_realloc(ptr, size)
    else
        sys.mi_realloc_aligned(ptr, new_len, align_bytes);
}

// ---------------------------------------------------------------------------
// Allocator interface
// ---------------------------------------------------------------------------

const vtable: std.mem.Allocator.VTable = .{
    .alloc = allocFn,
    .resize = resizeFn,
    .remap = remapFn,
    .free = freeFn,
};

/// The mimalloc allocator. Pass it as the allocator for your collections,
/// `std.heap.ArenaAllocator`, and so on.
pub const allocator: std.mem.Allocator = .{ .ptr = undefined, .vtable = &vtable };

/// A zero-sized type wrapping the global mimalloc allocator (mirrors the Rust
/// `MiMalloc`). Use [`MiAllocator.allocator`] to obtain the `std.mem.Allocator`.
pub const MiAllocator = struct {
    pub fn allocator(self: MiAllocator) std.mem.Allocator {
        _ = self;
        return .{ .ptr = undefined, .vtable = &vtable };
    }
};

/// Alias for [`MiAllocator`], mirroring the Rust binding.
pub const MiMalloc = MiAllocator;

fn allocFn(_: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
    _ = ret_addr;
    std.debug.assert(len > 0);
    const align_bytes = alignment.toByteUnits();
    const ptr = if (mallocAlignedSize(len, align_bytes)) |size|
        (if (size <= small_size_max)
            sys.mi_wmalloc_small(wsizeFromSize(size))
        else
            sys.mi_malloc(size))
    else
        sys.mi_malloc_aligned(len, align_bytes);
    const p = ptr orelse return null;
    std.debug.assert(alignment.check(@intFromPtr(p)));
    return @ptrCast(p);
}

fn resizeFn(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
    _ = alignment;
    _ = ret_addr;
    std.debug.assert(new_len > 0);
    // shrinking in place always works; growing works when the block has enough
    // usable capacity already (the caller only assumes `new_len` is usable)
    if (new_len <= memory.len) return true;
    return new_len <= sys.mi_usable_size(memory.ptr);
}

fn remapFn(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
    _ = ret_addr;
    std.debug.assert(new_len > 0);
    if (new_len <= memory.len or new_len <= sys.mi_usable_size(memory.ptr)) {
        return memory.ptr;
    }
    const align_bytes = alignment.toByteUnits();
    const ptr = reallocAligned(memory.ptr, align_bytes, new_len) orelse return null;
    std.debug.assert(alignment.check(@intFromPtr(ptr)));
    return @ptrCast(ptr);
}

fn freeFn(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
    _ = ret_addr;
    freeSized(memory.ptr, memory.len, alignment.toByteUnits());
}

// ---------------------------------------------------------------------------
// First-class heaps
// ---------------------------------------------------------------------------

/// A first-class mimalloc heap.
///
/// A heap can allocate from any thread, and its blocks can be freed from any
/// thread (also through [`allocator`]). Call [`Heap.deinit`] to delete it; its
/// live blocks are then migrated to the main heap. Use [`Heap.destroy`] (which
/// frees all its live blocks at once) instead when they are no longer needed.
pub const Heap = struct {
    raw: *sys.mi_heap_t,

    /// Create a new heap; returns an error when the system is out of memory.
    pub fn new() error{OutOfMemory}!Heap {
        return tryNew() orelse error.OutOfMemory;
    }

    /// Create a new heap, or return `null` when out of memory.
    pub fn tryNew() ?Heap {
        return .{ .raw = sys.mi_heap_new() orelse return null };
    }

    /// Create a new heap that only allocates in `arena`.
    /// When the arena is full, allocation fails; the heap never falls back to
    /// other memory.
    pub fn newInArena(arena: Arena) error{OutOfMemory}!Heap {
        return tryNewInArena(arena) orelse error.OutOfMemory;
    }

    /// Create a new heap that only allocates in `arena`, or `null` on failure.
    pub fn tryNewInArena(arena: Arena) ?Heap {
        return .{ .raw = sys.mi_heap_new_in_arena(arena.id) orelse return null };
    }

    /// The allocator that allocates from this heap.
    pub fn allocator(self: *const Heap) std.mem.Allocator {
        return .{ .ptr = @ptrCast(self.raw), .vtable = &heap_vtable };
    }

    /// Allocate a block of `len` bytes with `alignment`; returns `null` when out
    /// of memory.
    pub fn alloc(self: *const Heap, len: usize, alignment: std.mem.Alignment) ?[*]u8 {
        return heapAlloc(self.raw, len, alignment);
    }

    /// Allocate a zero-initialized block.
    pub fn allocZeroed(self: *const Heap, len: usize, alignment: std.mem.Alignment) ?[*]u8 {
        return heapAllocZeroed(self.raw, len, alignment);
    }

    /// Free a block.
    pub fn free(self: *const Heap, ptr: ?*anyopaque, len: usize, alignment: std.mem.Alignment) void {
        _ = self;
        freeSized(ptr, len, alignment.toByteUnits());
    }

    /// Does this heap contain the block `ptr` points into?
    pub fn contains(self: *const Heap, ptr: ?*const anyopaque) bool {
        return sys.mi_heap_contains(self.raw, ptr);
    }

    /// Return unused memory of this heap to the OS.
    pub fn collect(self: *const Heap, force: bool) void {
        sys.mi_heap_collect(self.raw, force);
    }

    /// The heap statistics in JSON format (free with [`MiString.deinit`]).
    pub fn statsJson(self: *const Heap) ?MiString {
        return MiString.fromRaw(sys.mi_heap_stats_get_json(self.raw, 0, null));
    }

    /// Delete the heap; its live blocks are migrated to the main heap.
    pub fn deinit(self: *Heap) void {
        sys.mi_heap_delete(self.raw);
        self.* = undefined;
    }

    /// Destroy the heap and free all its live blocks at once.
    ///
    /// No block of this heap may be used afterwards.
    pub fn destroy(self: *Heap) void {
        sys.mi_heap_destroy(self.raw);
        self.* = undefined;
    }
};

const heap_vtable: std.mem.Allocator.VTable = .{
    .alloc = heapAllocFn,
    .resize = heapResizeFn,
    .remap = heapRemapFn,
    .free = heapFreeFn,
};

inline fn heapOf(ctx: *anyopaque) *sys.mi_heap_t {
    return @ptrCast(@alignCast(ctx));
}

fn heapAlloc(heap: *sys.mi_heap_t, len: usize, alignment: std.mem.Alignment) ?[*]u8 {
    std.debug.assert(len > 0);
    const align_bytes = alignment.toByteUnits();
    const ptr = if (mallocAlignedSize(len, align_bytes)) |size|
        (if (size <= small_size_max)
            sys.mi_heap_malloc_small(heap, size)
        else
            sys.mi_heap_malloc(heap, size))
    else
        sys.mi_heap_malloc_aligned(heap, len, align_bytes);
    const p = ptr orelse return null;
    std.debug.assert(alignment.check(@intFromPtr(p)));
    return @ptrCast(p);
}

fn heapAllocZeroed(heap: *sys.mi_heap_t, len: usize, alignment: std.mem.Alignment) ?[*]u8 {
    std.debug.assert(len > 0);
    const align_bytes = alignment.toByteUnits();
    const ptr = if (mallocAlignedSize(len, align_bytes)) |size|
        (if (size <= small_size_max)
            sys.mi_heap_zalloc_small(heap, size)
        else
            sys.mi_heap_zalloc(heap, size))
    else
        sys.mi_heap_zalloc_aligned(heap, len, align_bytes);
    const p = ptr orelse return null;
    std.debug.assert(alignment.check(@intFromPtr(p)));
    return @ptrCast(p);
}

fn heapAllocFn(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
    _ = ret_addr;
    return heapAlloc(heapOf(ctx), len, alignment);
}

fn heapResizeFn(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
    _ = alignment;
    _ = ret_addr;
    std.debug.assert(new_len > 0);
    if (new_len <= memory.len) return true;
    return new_len <= sys.mi_usable_size(memory.ptr);
}

fn heapRemapFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
    _ = ret_addr;
    std.debug.assert(new_len > 0);
    if (new_len <= memory.len or new_len <= sys.mi_usable_size(memory.ptr)) {
        return memory.ptr;
    }
    const heap = heapOf(ctx);
    const align_bytes = alignment.toByteUnits();
    const ptr = if (mallocAlignedSize(new_len, align_bytes)) |size|
        sys.mi_heap_realloc(heap, memory.ptr, size)
    else
        sys.mi_heap_realloc_aligned(heap, memory.ptr, new_len, align_bytes);
    const p = ptr orelse return null;
    std.debug.assert(alignment.check(@intFromPtr(p)));
    return @ptrCast(p);
}

fn heapFreeFn(_: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
    _ = ret_addr;
    freeSized(memory.ptr, memory.len, alignment.toByteUnits());
}

// ---------------------------------------------------------------------------
// Arenas
// ---------------------------------------------------------------------------

/// Options for [`Arena.reserveFromOs`].
pub const ReserveOptions = struct {
    /// Only heaps created with [`Heap.newInArena`] allocate from the arena. If
    /// not set, any heap may allocate from it, including the global allocator.
    exclusive: bool = false,
    /// Commit all memory up front instead of on first use.
    commit: bool = false,
    /// Use large OS pages (such as 2 MiB pages) if available; such memory is
    /// never returned to the OS.
    allow_large_pages: bool = false,
};

/// Describes memory passed to [`Arena.fromExternalMemory`].
pub const ExternalMemory = struct {
    /// Only heaps created with [`Heap.newInArena`] allocate from the arena. If
    /// not set, any heap may allocate from it, including the global allocator.
    exclusive: bool = false,
    /// The memory is already committed (readable and writable). If not,
    /// mimalloc commits parts of it with OS calls before use.
    committed: bool = false,
    /// The memory is all zeros.
    zeroed: bool = false,
    /// mimalloc never decommits, resets, or protects any part of the memory.
    pinned: bool = false,
    /// The NUMA node of the memory, if known.
    numa_node: ?i16 = null,
};

/// Arenas are large memory areas (usually 1GiB+) from which mimalloc allocates
/// memory.
///
/// The arenas are usually allocated on-demand from the OS but can be reserved
/// explicitly. It is also possible to give previously allocated memory to
/// mimalloc to manage. Heaps can be associated with a specific arena to only
/// allocate memory from that arena.
pub const Arena = struct {
    // a non-null `mi_arena_id_t` (null means no arena)
    id: *anyopaque,

    /// Construct an arena by reserving memory from the OS.
    pub fn reserveFromOs(size: usize, options: ReserveOptions) ?Arena {
        var id: sys.mi_arena_id_t = null;
        if (sys.mi_reserve_os_memory_ex(size, options.commit, options.allow_large_pages, options.exclusive, &id) != 0) {
            return null;
        }
        return .{ .id = id orelse return null };
    }

    /// Construct an arena from a static memory buffer.
    ///
    /// This function is safe because the static memory buffer lives for the
    /// entire process lifetime and will not be freed before the process exits.
    pub fn fromStaticMemory(memory: []u8, exclusive: bool) ?Arena {
        const info = ExternalMemory{
            .exclusive = exclusive,
            .committed = true,
            .zeroed = false,
            .pinned = true,
            .numa_node = null,
        };
        return fromExternalMemory(memory, info);
    }

    /// Construct an arena from externally managed OS memory.
    ///
    /// - `memory` must have a longer lifetime than the returned arena.
    /// - `info` must describe the memory correctly. Unless both `info.pinned`
    ///   and `info.committed` are set, the memory must come directly from the OS
    ///   (for example `mmap`/`VirtualAlloc`), because mimalloc may commit,
    ///   decommit, or reset parts of it with OS calls.
    pub fn fromExternalMemory(memory: []u8, info: ExternalMemory) ?Arena {
        var id: sys.mi_arena_id_t = null;
        const ok = sys.mi_manage_os_memory_ex(
            memory.ptr,
            memory.len,
            info.committed,
            info.pinned,
            info.zeroed,
            if (info.numa_node) |node| node else -1,
            info.exclusive,
            &id,
        );
        if (!ok) return null;
        return .{ .id = id orelse return null };
    }

    /// Is `ptr` inside this arena?
    pub fn contains(self: Arena, ptr: ?*const anyopaque) bool {
        return sys.mi_arena_contains(self.id, ptr);
    }

    /// The memory area of this arena, including the metadata mimalloc keeps at
    /// its start.
    pub fn area(self: Arena) []u8 {
        var size: usize = 0;
        const start = sys.mi_arena_area(self.id, &size) orelse return &.{};
        const p: [*]u8 = @ptrCast(start);
        return p[0..size];
    }

    /// The minimum size of an arena.
    pub fn minSize() usize {
        return sys.mi_arena_min_size();
    }

    /// The alignment of the start of an arena.
    pub fn minAlignment() usize {
        return sys.mi_arena_min_alignment();
    }

    /// The largest block that can be allocated in an arena.
    pub fn maxObjectSize() usize {
        return sys.mi_arena_max_object_size();
    }
};

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// A string allocated by mimalloc, freed with [`MiString.deinit`].
pub const MiString = struct {
    ptr: [*:0]u8,

    pub fn fromRaw(ptr: ?[*:0]u8) ?MiString {
        return .{ .ptr = ptr orelse return null };
    }

    /// The string contents (without the terminating zero).
    pub fn slice(self: MiString) []const u8 {
        return self.span();
    }

    /// The zero-terminated string contents.
    pub fn span(self: MiString) [:0]const u8 {
        return std.mem.span(self.ptr);
    }

    pub fn deinit(self: MiString) void {
        sys.mi_free(self.ptr);
    }
};

/// The mimalloc version, e.g. `30700` for v3.7.0.
pub fn version() u32 {
    return @intCast(sys.mi_version());
}

/// The usable size of an allocation (at least the requested size).
///
/// `ptr` must be null or point into a live mimalloc allocation.
pub fn usableSize(ptr: ?*const anyopaque) usize {
    return sys.mi_usable_size(ptr);
}

/// The size that would be allocated for a request of `size` bytes.
pub fn goodSize(size: usize) usize {
    return sys.mi_good_size(size);
}

/// Return unused memory to the OS; with `force` all thread-local caches are
/// freed as well.
pub fn collect(force: bool) void {
    sys.mi_collect(force);
}

/// Print the process statistics (by default to stderr).
pub fn statsPrint() void {
    sys.mi_stats_print_out(null, null);
}

/// Reset the process statistics.
pub fn statsReset() void {
    sys.mi_stats_reset();
}

/// The process statistics in JSON format (free with [`MiString.deinit`]).
pub fn statsJson() ?MiString {
    return MiString.fromRaw(sys.mi_stats_get_json(0, null));
}

/// The value of an option (see `sys.mi_option_*`).
pub fn optionGet(option: sys.mi_option_t) c_long {
    return sys.mi_option_get(option);
}

/// Set the value of an option (see `sys.mi_option_*`).
pub fn optionSet(option: sys.mi_option_t, value: c_long) void {
    sys.mi_option_set(option, value);
}

/// Is an option enabled (i.e. non-zero)?
pub fn optionIsEnabled(option: sys.mi_option_t) bool {
    return sys.mi_option_is_enabled(option);
}

/// Enable or disable an option.
pub fn optionSetEnabled(option: sys.mi_option_t, enable: bool) void {
    sys.mi_option_set_enabled(option, enable);
}

// ---------------------------------------------------------------------------
// Tests for the low-level helpers (the allocator is tested in `tests/`)
// ---------------------------------------------------------------------------

test "good size and version" {
    try std.testing.expect(goodSize(100) >= 100);
    try std.testing.expectEqual(@as(u32, @intCast(sys.MI_MALLOC_VERSION)), version());
    try std.testing.expectEqual(@as(usize, 0), usableSize(null));
}

test "wsize rounding" {
    try std.testing.expectEqual(@as(usize, 1), wsizeFromSize(1));
    try std.testing.expectEqual(@as(usize, 2), wsizeFromSize(9));
    try std.testing.expectEqual(@as(usize, 1), wsizeFromSize(@sizeOf(usize)));
}
