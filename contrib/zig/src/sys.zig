// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.
//
// Derived from the mimalloc C API and the Rust bindings in `contrib/rust/sys`
// (MIT licensed).

//! Raw bindings to the mimalloc C API (`mimalloc.h` and `mimalloc-stats.h`).
//!
//! See the C header for the documentation of each function. The C library is
//! built and linked by the `mimalloc` Zig package; see `mimalloc.zig` for the
//! allocator interface and safe helpers.

const std = @import("std");

pub const MI_MALLOC_VERSION: c_int = 30702;
pub const MI_SMALL_WSIZE_MAX: usize = 128;
pub const MI_SMALL_SIZE_MAX: usize = MI_SMALL_WSIZE_MAX * @sizeOf(usize);

/// A first-class heap; can be used from any thread.
pub const mi_heap_t = opaque {};

/// A thread-local heap.
pub const mi_theap_t = opaque {};

pub const mi_arena_id_t = ?*anyopaque;

pub const mi_subproc_id_t = extern struct {
    _mi_subproc_id: ?*anyopaque,
};

pub const mi_heap_area_t = extern struct {
    blocks: ?*anyopaque,
    reserved: usize,
    committed: usize,
    used: usize,
    block_size: usize,
    full_block_size: usize,
    reserved1: ?*anyopaque,
};

pub const mi_deferred_free_fun = *const fn (force: bool, heartbeat: c_ulonglong, arg: ?*anyopaque) callconv(.c) void;
pub const mi_output_fun = *const fn (msg: [*:0]const u8, arg: ?*anyopaque) callconv(.c) void;
pub const mi_error_fun = *const fn (err: c_int, arg: ?*anyopaque) callconv(.c) void;
pub const mi_block_visit_fun = *const fn (
    heap: *const mi_heap_t,
    area: *const mi_heap_area_t,
    block: ?*anyopaque,
    block_size: usize,
    arg: ?*anyopaque,
) callconv(.c) bool;
pub const mi_heap_visit_fun = *const fn (heap: *mi_heap_t, arg: ?*anyopaque) callconv(.c) bool;
pub const mi_commit_fun_t = *const fn (
    commit: bool,
    start: ?*anyopaque,
    size: usize,
    is_zero: *bool,
    user_arg: ?*anyopaque,
) callconv(.c) bool;

pub const mi_option_t = c_int;
pub const mi_option_show_errors: mi_option_t = 0;
pub const mi_option_show_stats: mi_option_t = 1;
pub const mi_option_verbose: mi_option_t = 2;
pub const mi_option_arena_eager_commit: mi_option_t = 4;
pub const mi_option_purge_decommits: mi_option_t = 5;
pub const mi_option_allow_large_os_pages: mi_option_t = 6;
pub const mi_option_reserve_huge_os_pages: mi_option_t = 7;
pub const mi_option_reserve_huge_os_pages_at: mi_option_t = 8;
pub const mi_option_reserve_os_memory: mi_option_t = 9;
pub const mi_option_purge_delay: mi_option_t = 15;
pub const mi_option_use_numa_nodes: mi_option_t = 16;
pub const mi_option_disallow_os_alloc: mi_option_t = 17;
pub const mi_option_os_tag: mi_option_t = 18;
pub const mi_option_max_errors: mi_option_t = 19;
pub const mi_option_max_warnings: mi_option_t = 20;
pub const mi_option_destroy_on_exit: mi_option_t = 22;
pub const mi_option_arena_reserve: mi_option_t = 23;
pub const mi_option_arena_purge_mult: mi_option_t = 24;
pub const mi_option_disallow_arena_alloc: mi_option_t = 26;
pub const mi_option_retry_on_oom: mi_option_t = 27;
pub const mi_option_guarded_min: mi_option_t = 29;
pub const mi_option_guarded_max: mi_option_t = 30;
pub const mi_option_deprecated_unsafe_guarded_precise: mi_option_t = 31;
pub const mi_option_guarded_sample_rate: mi_option_t = 32;
pub const mi_option_guarded_sample_seed: mi_option_t = 33;
pub const mi_option_generic_collect: mi_option_t = 34;
pub const mi_option_page_reclaim_on_free: mi_option_t = 35;
pub const mi_option_page_full_retain: mi_option_t = 36;
pub const mi_option_page_max_candidates: mi_option_t = 37;
pub const mi_option_max_vabits: mi_option_t = 38;
pub const mi_option_pagemap_commit: mi_option_t = 39;
pub const mi_option_page_commit_on_demand: mi_option_t = 40;
pub const mi_option_page_max_reclaim: mi_option_t = 41;
pub const mi_option_page_cross_thread_max_reclaim: mi_option_t = 42;
pub const mi_option_allow_thp: mi_option_t = 43;
pub const mi_option_arena_purge_min_size: mi_option_t = 44;
pub const mi_option_arena_max_object_size: mi_option_t = 45;
pub const mi_option_arena_is_numa_local: mi_option_t = 46;
pub const mi_option_stats_merge_on_collect: mi_option_t = 47;
pub const mi_option_profile_alloc_interval: mi_option_t = 48;
pub const mi_option_profile_inuse_interval: mi_option_t = 49;
pub const mi_option_profile_time_interval: mi_option_t = 50;
pub const mi_option_profile_sample_rate: mi_option_t = 51;
pub const mi_option_stats_merge_threshold: mi_option_t = 52;
pub const mi_option_arena_purge_immediate_size: mi_option_t = 53;
/// Use memory tagging (MTE) if available (with the `mte` build option): 0=off, 1=on (default), and on Linux 2=sync, 3=async, 4=preferred tag check mode.
pub const mi_option_mte: mi_option_t = 54;
pub const _mi_option_last: mi_option_t = 55;

// standard malloc interface
pub extern fn mi_malloc(size: usize) ?*anyopaque;
pub extern fn mi_calloc(count: usize, size: usize) ?*anyopaque;
pub extern fn mi_realloc(p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_expand(p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_free(p: ?*anyopaque) void;
pub extern fn mi_strdup(s: [*:0]const u8) ?[*:0]u8;
pub extern fn mi_strndup(s: [*:0]const u8, n: usize) ?[*:0]u8;
pub extern fn mi_realpath(fname: [*:0]const u8, resolved_name: ?[*:0]u8) ?[*:0]u8;

// extended allocation
pub extern fn mi_malloc_small(size: usize) ?*anyopaque;
pub extern fn mi_zalloc_small(size: usize) ?*anyopaque;
pub extern fn mi_zalloc(size: usize) ?*anyopaque;
pub extern fn mi_mallocn(count: usize, size: usize) ?*anyopaque;
pub extern fn mi_reallocn(p: ?*anyopaque, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_reallocf(p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_usable_size(p: ?*const anyopaque) usize;
pub extern fn mi_good_size(size: usize) usize;
pub extern fn mi_free_sized(p: ?*anyopaque, size: usize) void;
pub extern fn mi_free_size(p: ?*anyopaque, size: usize) void;
pub extern fn mi_free_small(p: ?*anyopaque) void;
pub extern fn mi_free_small_nonnull(p: *anyopaque) void;
pub extern fn mi_free_small_local(p: ?*anyopaque) void;
pub extern fn mi_free_small_local_nonnull(p: *anyopaque) void;
pub extern fn mi_thread_id_of(p: ?*const anyopaque) usize;

// allocation in machine words (`wsize <= MI_SMALL_WSIZE_MAX`); not exported from a dll
pub extern fn mi_wmalloc_small(wsize: usize) ?*anyopaque;
pub extern fn mi_wzalloc_small(wsize: usize) ?*anyopaque;

// aligned allocation
pub extern fn mi_malloc_aligned(size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_malloc_aligned_at(size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_zalloc_aligned(size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_zalloc_aligned_at(size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_calloc_aligned(count: usize, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_calloc_aligned_at(count: usize, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_realloc_aligned(p: ?*anyopaque, newsize: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_realloc_aligned_at(p: ?*anyopaque, newsize: usize, alignment: usize, offset: usize) ?*anyopaque;

// internals
pub extern fn mi_register_deferred_free(deferred_free: ?mi_deferred_free_fun, arg: ?*anyopaque) void;
pub extern fn mi_register_output(out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_register_error(fun: ?mi_error_fun, arg: ?*anyopaque) void;
pub extern fn mi_collect(force: bool) void;
pub extern fn mi_version() c_int;
pub extern fn mi_options_print() void;
pub extern fn mi_process_info_print() void;
pub extern fn mi_options_print_out(out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_process_info_print_out(out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_process_info(
    elapsed_msecs: ?*usize,
    user_msecs: ?*usize,
    system_msecs: ?*usize,
    current_rss: ?*usize,
    peak_rss: ?*usize,
    current_commit: ?*usize,
    peak_commit: ?*usize,
    page_faults: ?*usize,
) void;
pub extern fn mi_process_init() void;
pub extern fn mi_process_done() void;
pub extern fn mi_thread_init() void;
pub extern fn mi_thread_done() void;
pub extern fn mi_thread_set_in_threadpool() void;

// allocation that also returns the usable size
pub extern fn mi_umalloc(size: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_uzalloc(size: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_ucalloc(count: usize, size: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_urealloc(
    p: ?*anyopaque,
    newsize: usize,
    usable_size_pre: ?*usize,
    usable_size_post: ?*usize,
) ?*anyopaque;
pub extern fn mi_ufree(p: ?*anyopaque, usable_size: ?*usize) void;
pub extern fn mi_umalloc_aligned(size: usize, alignment: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_uzalloc_aligned(size: usize, alignment: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_urealloc_aligned(
    p: ?*anyopaque,
    newsize: usize,
    alignment: usize,
    usable_size_pre: ?*usize,
    usable_size_post: ?*usize,
) ?*anyopaque;
pub extern fn mi_umalloc_small(size: usize, usable_size: ?*usize) ?*anyopaque;
pub extern fn mi_uzalloc_small(size: usize, usable_size: ?*usize) ?*anyopaque;

// first-class heaps
pub extern fn mi_heap_new() ?*mi_heap_t;
pub extern fn mi_heap_delete(heap: *mi_heap_t) void;
pub extern fn mi_heap_destroy(heap: *mi_heap_t) void;
pub extern fn mi_thread_heap_release(heap: *mi_heap_t) void;
pub extern fn mi_heap_set_numa_affinity(heap: *mi_heap_t, numa_node: c_int) void;
pub extern fn mi_heap_set_debug_fill_preserve(heap: *mi_heap_t, preserve: usize) void;
pub extern fn mi_heap_collect(heap: *mi_heap_t, force: bool) void;
pub extern fn mi_heap_main() ?*mi_heap_t;
pub extern fn mi_heap_of(p: ?*const anyopaque) ?*mi_heap_t;
pub extern fn mi_heap_contains(heap: *const mi_heap_t, p: ?*const anyopaque) bool;
pub extern fn mi_any_heap_contains(p: ?*const anyopaque) bool;

pub extern fn mi_heap_malloc(heap: *mi_heap_t, size: usize) ?*anyopaque;
pub extern fn mi_heap_zalloc(heap: *mi_heap_t, size: usize) ?*anyopaque;
pub extern fn mi_heap_calloc(heap: *mi_heap_t, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_heap_mallocn(heap: *mi_heap_t, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_heap_malloc_small(heap: *mi_heap_t, size: usize) ?*anyopaque;
pub extern fn mi_heap_zalloc_small(heap: *mi_heap_t, size: usize) ?*anyopaque;
pub extern fn mi_heap_realloc(heap: *mi_heap_t, p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_heap_reallocn(heap: *mi_heap_t, p: ?*anyopaque, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_heap_reallocf(heap: *mi_heap_t, p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_heap_strdup(heap: *mi_heap_t, s: [*:0]const u8) ?[*:0]u8;
pub extern fn mi_heap_strndup(heap: *mi_heap_t, s: [*:0]const u8, n: usize) ?[*:0]u8;
pub extern fn mi_heap_realpath(heap: *mi_heap_t, fname: [*:0]const u8, resolved_name: ?[*:0]u8) ?[*:0]u8;

pub extern fn mi_heap_malloc_aligned(heap: *mi_heap_t, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_malloc_aligned_at(heap: *mi_heap_t, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_heap_zalloc_aligned(heap: *mi_heap_t, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_zalloc_aligned_at(heap: *mi_heap_t, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_heap_calloc_aligned(heap: *mi_heap_t, count: usize, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_calloc_aligned_at(heap: *mi_heap_t, count: usize, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_heap_realloc_aligned(heap: *mi_heap_t, p: ?*anyopaque, newsize: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_realloc_aligned_at(heap: *mi_heap_t, p: ?*anyopaque, newsize: usize, alignment: usize, offset: usize) ?*anyopaque;

// zero initialized re-allocation: copies `min(oldsize,newsize)` bytes and zeroes the rest
pub extern fn mi_rezalloc_sized(p: ?*anyopaque, oldsize: usize, newsize: usize) ?*anyopaque;
pub extern fn mi_recalloc_sized(p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize) ?*anyopaque;
pub extern fn mi_rezalloc_aligned_sized(p: ?*anyopaque, oldsize: usize, newsize: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_rezalloc_aligned_at_sized(p: ?*anyopaque, oldsize: usize, newsize: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_recalloc_aligned_sized(p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_recalloc_aligned_at_sized(p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_heap_rezalloc_sized(heap: *mi_heap_t, p: ?*anyopaque, oldsize: usize, newsize: usize) ?*anyopaque;
pub extern fn mi_heap_recalloc_sized(heap: *mi_heap_t, p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize) ?*anyopaque;
pub extern fn mi_heap_rezalloc_aligned_sized(heap: *mi_heap_t, p: ?*anyopaque, oldsize: usize, newsize: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_rezalloc_aligned_at_sized(heap: *mi_heap_t, p: ?*anyopaque, oldsize: usize, newsize: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_heap_recalloc_aligned_sized(heap: *mi_heap_t, p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_heap_recalloc_aligned_at_sized(heap: *mi_heap_t, p: ?*anyopaque, oldcount: usize, newcount: usize, size: usize, alignment: usize, offset: usize) ?*anyopaque;

/// Aliases matching the names used in `mimalloc.h` (the `_sized` suffix selects
/// the size-aware variant).
pub const mi_rezalloc = mi_rezalloc_sized;
pub const mi_recalloc = mi_recalloc_sized;
pub const mi_rezalloc_aligned = mi_rezalloc_aligned_sized;
pub const mi_rezalloc_aligned_at = mi_rezalloc_aligned_at_sized;
pub const mi_recalloc_aligned = mi_recalloc_aligned_sized;
pub const mi_recalloc_aligned_at = mi_recalloc_aligned_at_sized;
pub const mi_heap_rezalloc = mi_heap_rezalloc_sized;
pub const mi_heap_recalloc = mi_heap_recalloc_sized;
pub const mi_heap_rezalloc_aligned = mi_heap_rezalloc_aligned_sized;
pub const mi_heap_rezalloc_aligned_at = mi_heap_rezalloc_aligned_at_sized;
pub const mi_heap_recalloc_aligned = mi_heap_recalloc_aligned_sized;
pub const mi_heap_recalloc_aligned_at = mi_heap_recalloc_aligned_at_sized;

// visiting heap areas and blocks
pub extern fn mi_heap_visit_blocks(heap: *mi_heap_t, visit_blocks: bool, visitor: ?mi_block_visit_fun, arg: ?*anyopaque) bool;
pub extern fn mi_heap_visit_abandoned_blocks(heap: *mi_heap_t, visit_blocks: bool, visitor: ?mi_block_visit_fun, arg: ?*anyopaque) bool;

// arenas
pub extern fn mi_is_redirected() bool;
pub extern fn mi_reserve_huge_os_pages_interleave(pages: usize, numa_nodes: usize, timeout_msecs: usize) c_int;
pub extern fn mi_reserve_huge_os_pages_at(pages: usize, numa_node: c_int, timeout_msecs: usize) c_int;
pub extern fn mi_reserve_os_memory(size: usize, commit: bool, allow_large: bool) c_int;
pub extern fn mi_manage_os_memory(
    start: ?*anyopaque,
    size: usize,
    is_committed: bool,
    is_pinned: bool,
    is_zero: bool,
    numa_node: c_int,
) bool;
pub extern fn mi_debug_show_arenas() void;
pub extern fn mi_arenas_print() void;
pub extern fn mi_arenas_purge() void;
pub extern fn mi_arena_min_alignment() usize;
pub extern fn mi_arena_min_size() usize;
pub extern fn mi_arena_max_object_size() usize;
pub extern fn mi_arena_area(arena_id: mi_arena_id_t, size: ?*usize) ?*anyopaque;
pub extern fn mi_reserve_huge_os_pages_at_ex(pages: usize, numa_node: c_int, timeout_msecs: usize, exclusive: bool, arena_id: ?*mi_arena_id_t) c_int;
pub extern fn mi_reserve_os_memory_ex(size: usize, commit: bool, allow_large: bool, exclusive: bool, arena_id: ?*mi_arena_id_t) c_int;
pub extern fn mi_manage_os_memory_ex(
    start: ?*anyopaque,
    size: usize,
    is_committed: bool,
    is_pinned: bool,
    is_zero: bool,
    numa_node: c_int,
    exclusive: bool,
    arena_id: ?*mi_arena_id_t,
) bool;
pub extern fn mi_arena_contains(arena_id: mi_arena_id_t, p: ?*const anyopaque) bool;
pub extern fn mi_heap_new_in_arena(arena_id: mi_arena_id_t) ?*mi_heap_t;

// sub-processes
pub extern fn mi_subproc_current() mi_subproc_id_t;
pub extern fn mi_subproc_new() mi_subproc_id_t;
pub extern fn mi_subproc_destroy(subproc: mi_subproc_id_t) void;
pub extern fn mi_subproc_add_current_thread(subproc: mi_subproc_id_t) void;
pub extern fn mi_subproc_visit_heaps(subproc: mi_subproc_id_t, visitor: ?mi_heap_visit_fun, arg: ?*anyopaque) bool;

// thread-local heaps
pub extern fn mi_heap_get_theap(heap: *mi_heap_t) ?*mi_theap_t;
pub extern fn mi_theap_get_heap(theap: *const mi_theap_t) ?*mi_heap_t;
pub extern fn mi_theap_set_default(theap: *mi_theap_t) ?*mi_theap_t;
pub extern fn mi_theap_get_default() ?*mi_theap_t;
pub extern fn mi_theap_collect(theap: *mi_theap_t, force: bool) void;
pub extern fn mi_theap_malloc(theap: *mi_theap_t, size: usize) ?*anyopaque;
pub extern fn mi_theap_zalloc(theap: *mi_theap_t, size: usize) ?*anyopaque;
pub extern fn mi_theap_calloc(theap: *mi_theap_t, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_theap_malloc_small(theap: *mi_theap_t, size: usize) ?*anyopaque;
pub extern fn mi_theap_zalloc_small(theap: *mi_theap_t, size: usize) ?*anyopaque;
pub extern fn mi_theap_malloc_aligned(theap: *mi_theap_t, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_theap_zalloc_aligned(theap: *mi_theap_t, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_theap_realloc(theap: *mi_theap_t, p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_theap_rezalloc_sized(theap: *mi_theap_t, p: ?*anyopaque, oldsize: usize, newsize: usize) ?*anyopaque;
pub extern fn mi_theap_wmalloc_small(theap: *mi_theap_t, wsize: usize) ?*anyopaque;
pub extern fn mi_theap_wzalloc_small(theap: *mi_theap_t, wsize: usize) ?*anyopaque;
pub extern fn mi_theap_delete(theap: *mi_theap_t) void;
pub extern fn mi_theap_quiescent_abandon(theap: *mi_theap_t) void;

pub const mi_theap_rezalloc = mi_theap_rezalloc_sized;

// experimental
pub extern fn mi_theap_guarded_set_sample_rate(theap: *mi_theap_t, sample_rate: usize, seed: usize) void;
pub extern fn mi_theap_guarded_set_size_bound(theap: *mi_theap_t, min: usize, max: usize) void;
pub extern fn mi_manage_memory(
    start: ?*anyopaque,
    size: usize,
    is_committed: bool,
    is_pinned: bool,
    is_zero: bool,
    numa_node: c_int,
    exclusive: bool,
    commit_fun: ?mi_commit_fun_t,
    commit_fun_arg: ?*anyopaque,
    arena_id: ?*mi_arena_id_t,
) bool;
pub extern fn mi_unsafe_heap_page_is_under_utilized(heap: *mi_heap_t, p: ?*anyopaque, perc_threshold: usize) bool;

// statistics
pub extern fn mi_stats_reset() void;
pub extern fn mi_stats_merge() void;
pub extern fn mi_stats_print_out(out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_stats_get_json(buf_size: usize, buf: ?[*]u8) ?[*:0]u8;
pub extern fn mi_heap_stats_get_json(heap: *mi_heap_t, buf_size: usize, buf: ?[*]u8) ?[*:0]u8;
pub extern fn mi_heap_stats_print_out(heap: *mi_heap_t, out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_heap_stats_merge_to_subproc(heap: *mi_heap_t) void;
pub extern fn mi_subproc_stats_get_json(subproc_id: mi_subproc_id_t, buf_size: usize, buf: ?[*]u8) ?[*:0]u8;
pub extern fn mi_subproc_stats_print_out(subproc_id: mi_subproc_id_t, out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_subproc_heap_stats_print_out(subproc_id: mi_subproc_id_t, out: ?mi_output_fun, arg: ?*anyopaque) void;
pub extern fn mi_stats_get_bin_size(bin: usize) usize;
pub extern fn mi_theap_stats_merge_to_heap(theap: *mi_theap_t) void;

// options
pub extern fn mi_option_is_enabled(option: mi_option_t) bool;
pub extern fn mi_option_enable(option: mi_option_t) void;
pub extern fn mi_option_disable(option: mi_option_t) void;
pub extern fn mi_option_set_enabled(option: mi_option_t, enable: bool) void;
pub extern fn mi_option_set_enabled_default(option: mi_option_t, enable: bool) void;
pub extern fn mi_option_get(option: mi_option_t) c_long;
pub extern fn mi_option_get_clamp(option: mi_option_t, min: c_long, max: c_long) c_long;
pub extern fn mi_option_get_size(option: mi_option_t) usize;
pub extern fn mi_option_set(option: mi_option_t, value: c_long) void;
pub extern fn mi_option_set_default(option: mi_option_t, value: c_long) void;

// posix and other standard interfaces
pub extern fn mi_cfree(p: ?*anyopaque) bool;
pub extern fn mi__expand(p: ?*anyopaque, newsize: usize) ?*anyopaque;
pub extern fn mi_malloc_size(p: ?*const anyopaque) usize;
pub extern fn mi_malloc_good_size(size: usize) usize;
pub extern fn mi_malloc_usable_size(p: ?*const anyopaque) usize;
pub extern fn mi_posix_memalign(p: *?*anyopaque, alignment: usize, size: usize) c_int;
pub extern fn mi_memalign(alignment: usize, size: usize) ?*anyopaque;
pub extern fn mi_valloc(size: usize) ?*anyopaque;
pub extern fn mi_pvalloc(size: usize) ?*anyopaque;
pub extern fn mi_aligned_alloc(alignment: usize, size: usize) ?*anyopaque;
pub extern fn mi_reallocarray(p: ?*anyopaque, count: usize, size: usize) ?*anyopaque;
pub extern fn mi_reallocarr(p: ?*anyopaque, count: usize, size: usize) c_int;
pub extern fn mi_aligned_recalloc(p: ?*anyopaque, newcount: usize, size: usize, alignment: usize) ?*anyopaque;
pub extern fn mi_aligned_offset_recalloc(p: ?*anyopaque, newcount: usize, size: usize, alignment: usize, offset: usize) ?*anyopaque;
pub extern fn mi_free_sized_aligned(p: ?*anyopaque, size: usize, alignment: usize) void;
pub extern fn mi_free_size_aligned(p: ?*anyopaque, size: usize, alignment: usize) void;
pub extern fn mi_free_aligned(p: ?*anyopaque, alignment: usize) void;
