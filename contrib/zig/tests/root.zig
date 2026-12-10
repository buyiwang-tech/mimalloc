// Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>
// SPDX-License-Identifier: MIT
// Part of the mimalloc Zig bindings; see the LICENSE file at the root of this
// repository for the full license text.

const std = @import("std");

test {
    _ = @import("allocator_test.zig");
    _ = @import("heap_test.zig");
    _ = @import("arena_test.zig");
    _ = @import("global_test.zig");
}
