# mimalloc for Zig

Zig bindings for [mimalloc](https://github.com/microsoft/mimalloc), a fast general purpose
allocator. The C sources in this repository are built and linked into any Zig artifact that
imports the `mimalloc` module; no separate library needs to be built or linked.

Requires Zig 0.17.0 or later (the build system API changed in Zig 0.17 and is not
compatible with 0.15/0.16).

## Quick start

Add the package to your `build.zig.zon` (with a local checkout, or a fetched archive):

```zig
.dependencies = .{
    .mimalloc = .{ .path = "path/to/mimalloc/contrib/zig" },
},
```

and import the module in your `build.zig`:

```zig
const mimalloc = b.dependency("mimalloc", .{
    .target = target,
    .optimize = optimize,
}).module("mimalloc");

exe.root_module.addImport("mimalloc", mimalloc);
```

Then pass `mimalloc.allocator` wherever an allocator is needed — it is the Zig equivalent of
installing a global allocator:

```zig
const std = @import("std");
const mimalloc = @import("mimalloc");

pub fn main() !void {
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(mimalloc.allocator);
    try list.appendSlice(mimalloc.allocator, "hello");
}
```

The allocator can also be obtained from the zero-sized `MiAllocator` (alias `MiMalloc`), which
mirrors the Rust binding: `MiAllocator{}.allocator()`.

> Zig has no `#[global_allocator]` attribute: every container and helper takes an explicit
> `std.mem.Allocator`, so passing `mimalloc.allocator` at the top of your program is all that is
> needed. To redirect the C `malloc`/`free` instead, build with `-Doverride=true` (see below).

## Options

### Build options

All options are passed to `zig build`, e.g. `zig build test -Dsecure=full`.

| Option | Description |
|--------|-------------|
| `secure` | Security mitigations: `off` (default), `basic`, `checked`, or `full` (as `-DMI_SECURE=ON`) |
| `override` | Also override `malloc`, `free`, etc. in the final binary |
| `debug` | Build mimalloc with assertions and internal checks |
| `debug-in-debug` | As `debug`, but only in Debug builds |
| `local-dynamic-tls` | Use the local-dynamic TLS model (for dynamically loaded libraries) |
| `no-thp` | Disable transparent huge pages by default on Linux |
| `win-direct-tls` | Advanced: use only the direct TLS slots on Windows (works only if the program uses fewer than 64 TLS slots in total) |
| `opt-arch` | Architecture specific optimizations (as `-DMI_OPT_ARCH=ON`) |
| `mte` | Memory tagging; requires MTE support at runtime (aarch64 Linux, Android, and Apple; on macOS also the MTE entitlement) |
| `pac` | Sign internal pointers with pointer authentication; requires PAC support at runtime (aarch64 Linux, Android, and Apple) |
| `env-prefix` | Custom environment option prefix (an identifier of at most 16 characters) |
| `defines` | Extra C defines, e.g. `-Ddefines="MI_DEBUG=3 MI_SKIP_COLLECT_ON_EXIT=1"` |
| `mimalloc-src-dir` | Path to the mimalloc source tree (containing `include/` and `src/`) |
| `atomic-lib` | Atomics library to link on 32-bit arm/riscv Linux (default: `atomic`) |

Extra C defines can also be passed in the `MIMALLOC_DEFINES` environment variable (separated by
spaces or commas); these take precedence over the defines set by the build options. The C sources
are located from `-Dmimalloc-src-dir`, `MIMALLOC_SRC_DIR`, or the enclosing repository.

### Runtime options

mimalloc reads its runtime options from `MIMALLOC_*` environment variables (see the
[environment options](https://github.com/microsoft/mimalloc#environment-options)), for example:

```sh
MIMALLOC_SHOW_STATS=1 zig build run     # print statistics at exit
MIMALLOC_VERBOSE=1 zig build run        # print verbose messages and statistics
```

Options can also be set from code (preferably at the start of `main`):

```zig
const mimalloc = @import("mimalloc");
const sys = mimalloc.sys;

mimalloc.optionSet(sys.mi_option_purge_delay, 100); // purge unused memory after 100ms
mimalloc.optionSetEnabled(sys.mi_option_show_stats, true);
```

## Programming with mimalloc

The `mimalloc` module provides:

- `allocator`: the global mimalloc allocator (`std.mem.Allocator`).
- `MiAllocator` / `MiMalloc`: a zero-sized wrapper exposing `allocator()`.
- `Heap`: first-class heaps that can be shared between threads; deleting a heap keeps its live
  blocks valid (`Heap.destroy` frees them all at once).
- `Arena`: reserve memory for heaps that only allocate in it (see [Arenas](#arenas)).
- `sys`: the raw C API (`mimalloc.h`).
- Helpers such as `version`, `usableSize`, `goodSize`, `collect`, `statsPrint`, `statsJson`, and
  the `optionGet`/`optionSet` functions.

### Statistics

```zig
mimalloc.statsPrint(); // print to stderr
if (mimalloc.statsJson()) |json| {
    defer json.deinit();
    std.debug.print("{s}\n", .{json.slice()});
}
mimalloc.collect(true); // return unused memory to the OS
```

### Heaps

A `Heap` can be used as an allocator for collections. Its blocks can be freed from any thread, and
`Heap.deinit` migrates any live blocks to the main heap:

```zig
var heap = try mimalloc.Heap.new();
defer heap.deinit();
const a = heap.allocator();
var list: std.ArrayList(u8) = .empty;
defer list.deinit(a);
try list.append(a, 42);
```

When all blocks of a heap are no longer needed, `Heap.destroy` frees them all at once, without
freeing each of them individually.

### Arenas

An arena is a large area of memory that heaps allocate from. A heap created with
`Heap.newInArena` only allocates in its arena, and returns null when the arena is full.

```zig
const mimalloc = @import("mimalloc");

const arena = mimalloc.Arena.reserveFromOs(mimalloc.Arena.minSize(), .{ .exclusive = true }) orelse
    return error.OutOfMemory;
var heap = try mimalloc.Heap.newInArena(arena);
defer heap.deinit();
```

- `Arena.reserveFromOs` reserves fresh OS memory; `Arena.fromStaticMemory` uses memory that lives
  forever (such as leaked memory); `Arena.fromExternalMemory` uses any other memory.
  They return `null` if the arena cannot be created.
- An `exclusive` arena keeps all other heaps out; otherwise any heap can use it as well.
- Arenas cannot be removed, so the backing memory must live until the process exits.
- Arenas need at least `Arena.minSize()` bytes (32 MiB on 64-bit), and their start is aligned to
  `Arena.minAlignment()` (64 KiB, or 256 MiB in secure mode), so memory at an unaligned address
  needs `max(minSize, minAlignment) + minAlignment` bytes.

## Building and publishing

The C sources are found by the build script in the following order:

1. The `-Dmimalloc-src-dir` build option.
2. The `MIMALLOC_SRC_DIR` environment variable.
3. The enclosing repository (`../../` from this `contrib/zig` directory).

To use the package from a local checkout, use a path dependency as shown above. To publish a
package based on these bindings, copy `contrib/zig`, vendor the sources next to `build.zig`
(`cp -r ../../include ../../src ../../LICENSE .`) and point `-Dmimalloc-src-dir` at the package
root (or set `MIMALLOC_SRC_DIR`). Rename the package if the name `mimalloc` is already taken.

## Testing

Keep all build artifacts inside the repository (`temp/`) by pointing both Zig cache
directories there. (A plain `zig build test` writes `.zig-cache/` and `zig-out/` into
`contrib/zig`; both are git-ignored, but the commands below keep everything in `temp/`.)

```sh
cd contrib/zig
ZIG_GLOBAL_CACHE_DIR=../../temp/zig/global-cache \
  zig build test --cache-dir ../../temp/zig/cache
ZIG_GLOBAL_CACHE_DIR=../../temp/zig/global-cache \
  zig build test -Doptimize=ReleaseFast --cache-dir ../../temp/zig/cache
ZIG_GLOBAL_CACHE_DIR=../../temp/zig/global-cache \
  zig build test -Dsecure=full --cache-dir ../../temp/zig/cache
ZIG_GLOBAL_CACHE_DIR=../../temp/zig/global-cache \
  zig build test -Doverride=true --cache-dir ../../temp/zig/cache
```

## Benchmarks

`zig build bench` compares `mimalloc.allocator` against the Zig standard library
allocators (`std.heap.smp_allocator`, `std.heap.c_allocator`, and
`std.heap.page_allocator`) on small/medium/large/huge alloc/free (up to 16 MiB),
batch churn, realloc growth, a 16 MiB pre-created vector fill, and a 4-thread
workload:

```sh
cd contrib/zig
ZIG_GLOBAL_CACHE_DIR=../../temp/zig/global-cache \
  zig build bench -Doptimize=ReleaseFast --cache-dir ../../temp/zig/cache
```

`ns/op` is the best of 3 runs (lower is better) and `MiB/s` is the total allocated
bytes per second. The `page_allocator` workloads are scaled down since it performs a
syscall per allocation. With `-Doverride=true`, `c_allocator` is mimalloc itself,
so run the benchmark without `-Doverride` to compare against the system `malloc`.

### Example results

Apple silicon (macOS), Zig 0.17.1, `-Doptimize=ReleaseFast`, best of 3 runs:

```text
allocator            workload                        ops      ns/op      MiB/s
-------------------- ------------------------ ---------- ---------- ----------
mimalloc             alloc/free 1..128 B         2000000       3.01    20449.0
smp_allocator        alloc/free 1..128 B         2000000       8.56     7184.9
c_allocator          alloc/free 1..128 B         2000000      14.85     4142.1
page_allocator       alloc/free 1..128 B           62500    1390.05       44.1
mimalloc             alloc/free 128..4K B         500000      10.50   191745.0
smp_allocator        alloc/free 128..4K B         500000       8.63   233344.8
c_allocator          alloc/free 128..4K B         500000      16.66   120843.9
page_allocator       alloc/free 128..4K B          15625    1370.19     1468.3
mimalloc             alloc/free 4K..256K B         64000      79.20  1598389.7
smp_allocator        alloc/free 4K..256K B         64000    1752.07    72255.8
c_allocator          alloc/free 4K..256K B         64000      69.50  1821427.0
page_allocator       alloc/free 4K..256K B          2000    2051.38    62654.2
mimalloc             alloc/free 256K..16M B         2000     443.71 18538614.5
smp_allocator        alloc/free 256K..16M B         2000    5285.88  1556173.9
c_allocator          alloc/free 256K..16M B         2000     162.33 50672019.0
page_allocator       alloc/free 256K..16M B           62    5856.19  1637370.4
mimalloc             vector 16 MiB (fill)             16  125203.13   127792.3
smp_allocator        vector 16 MiB (fill)             16  812002.63    19704.4
c_allocator          vector 16 MiB (fill)             16  124567.69   128444.2
page_allocator       vector 16 MiB (fill)              1  848709.00    18852.2
mimalloc             batch churn 8..512 B         102400       6.63    37313.0
smp_allocator        batch churn 8..512 B         102400       9.18    26942.7
c_allocator          batch churn 8..512 B         102400      21.58    11456.1
page_allocator       batch churn 8..512 B           3072    1485.95      167.7
mimalloc             realloc grow 64 B..64K       360000     174.91    58727.5
smp_allocator        realloc grow 64 B..64K       360000     746.30    13764.0
c_allocator          realloc grow 64 B..64K       360000      91.53   112221.9
page_allocator       realloc grow 64 B..64K        11250     894.06    11489.3
mimalloc             4 threads alloc/free        1000000       0.81    75738.4
smp_allocator        4 threads alloc/free        1000000       2.68    22955.2
c_allocator          4 threads alloc/free        1000000       5.95    10336.6
page_allocator       4 threads alloc/free          31250    3663.40       16.8
```

Numbers are machine and compiler dependent; run the command above on your own
system for comparable figures.

### Takeaways

The Zig binding adds no measurable overhead: the C library is compiled into the
same artifact and `mimalloc.allocator` only adds the same `std.mem.Allocator`
vtable dispatch as the other allocators, so the figures track native mimalloc.

- **Small blocks (1..128 B):** mimalloc's strongest case, ~2.8x faster than
  `smp_allocator` and ~4.9x faster than the system malloc.
- **Medium blocks (128 B..4 KiB):** `smp_allocator` is slightly faster (~20%);
  mimalloc is still ~1.6x faster than the system malloc.
- **Large blocks (4 KiB..256 KiB):** mimalloc is close to the system malloc
  (~14% behind) while `smp_allocator` is ~22x slower.
- **Huge blocks (256 KiB..16 MiB):** the system malloc is ~2.7x faster than
  mimalloc; mimalloc is still ~12x faster than `smp_allocator`. This is the
  band where mimalloc's small-object fast paths no longer apply.
- **Pre-created 16 MiB vector (allocate + fill + free):** mimalloc and the
  system malloc are indistinguishable (~125 µs per vector, within noise) and
  both are ~6.5x faster than `smp_allocator`. When the vector is filled with
  data, the memory writes — not the allocator — dominate.
- **Batch churn:** mimalloc is ~1.4x faster than `smp_allocator` and ~3x faster
  than the system malloc.
- **Realloc growth:** mimalloc's weakest case; the system malloc is ~1.9x faster,
  but mimalloc is still ~4.2x faster than `smp_allocator`.
- **Concurrent allocation (4 threads):** a clear mimalloc win, ~3.3x faster than
  `smp_allocator` and ~7.3x faster than the system malloc.
- **`page_allocator`:** a syscall-per-allocation lower bound, not a
  general-purpose comparison; its workloads are scaled down by 32x.

Overall, mimalloc is the best general choice here for small-object and
multi-threaded workloads, and is roughly on par with the system malloc for
4 KiB..256 KiB blocks. For 256 KiB..16 MiB it is slower than the system malloc
(~2.7x), and for a pre-created vector that is filled with data the two tie
because memory writes dominate. `smp_allocator` is competitive for
single-threaded medium blocks but falls far behind on large blocks, realloc, and
concurrency.

For a workload dominated by a few large, fully filled vectors (such as loading a
security's historical bars), allocator choice provides no measurable win; the
small-block advantages above do not apply, and the cost is dominated by the data
itself.

These are microbenchmarks: results depend on CPU, OS, compiler version, object
size/lifetime distribution, and thread count. Compare `ns/op` only within a
workload — the `ops` unit differs per row (alloc/free pairs, batch allocations,
realloc calls, pre-created vector builds, or aggregate thread operations).

## Custom environment prefix

When multiple instances of mimalloc are loaded in the same process, the runtime options of this
instance can be isolated by building with a custom prefix: options are then read as
`<PREFIX>_MIMALLOC_<option>` (and plain `MIMALLOC_<option>` variables are ignored). Set the prefix
with `-Denv-prefix=MYAPP` or the `MIMALLOC_ENV_PREFIX` environment variable when building:

```sh
MIMALLOC_ENV_PREFIX=MYAPP zig build
MYAPP_MIMALLOC_VERBOSE=1 zig build run
```

## License

Copyright (c) 2026 wangfeng <wangfengxy@sina.cn>.

The Zig bindings are MIT licensed; see the `LICENSE` file at the root of this
repository. They are derived from the mimalloc C library and the Rust bindings in
`contrib/rust` (also MIT licensed).
