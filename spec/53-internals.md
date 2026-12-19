# Internal representation, cost model and the limits of cleverness

The design should support the first application without permanently paying for every optional feature. It should also be possible to inspect with a debugger. Start with a straightforward representation and record the point at which a more specialized one becomes worthwhile.

## Handles and pools

```zig
pub fn Id(comptime Domain: type) type {
    return struct {
        pub const Kind = Domain;
        slot: u32,
        generation: u32,
    };
}

const NodeId = Id(struct {});
const ImageId = Id(struct {});
const OwnerId = Id(struct {});
const Range = struct { start: u32, count: u32 };
```

Use named distinct domain declarations in production so the compiler keeps kinds separate. A handle identifies a slot within one store. APIs crossing stores include a namespace. Check generation and bounds on every untrusted or deferred route. Retire a slot rather than letting generation wrap. [SlotMap](https://docs.rs/slotmap/latest/slotmap/) provides a useful precedent for stable keys independent of physical storage.

A dense store may swap-remove records. Maintain slot-to-dense and dense-to-slot maps. Never store a dense index in persistent application callbacks. During iteration queue structural edits. A debug mode checks the invariant that both maps compose to identity for every occupied slot. Forced random removal and reuse tests must cover the first slot, last slot and removing the last live entity.

## Proposed hot record budget

| Field group | Sketch bytes per node | Why hot |
|---|---:|---|
| parent and sibling traversal indices | 16 | layout traversal |
| local rectangle | 16 | placement and coarse culling |
| style and paint record indices | 8 | resolve immutable descriptors |
| dirty flags and kind | 4 | skip clean work |
| transform, clip and effect indices | 12 | compose and hit |
| version or epoch summary | 8 | validate cached outputs |

This is a 64-byte **budget**, not the measured size of a Zig type. At 100,000 mounted nodes that is about 6.10 MiB before payloads, pools, maps, semantic data and capacity slack. If two hit snapshots blindly clone all 64 bytes, the budget triples. Share stable geometry or persist only the needed hit entries. Compare timings before using a structure-of-arrays representation across every field.

Keep optional features out of this baseline. A label does not need a gesture arena, a timeline, a render target or a per-node map. A button might allocate one semantic descriptor and a compact activation route. A complex editor can own a large custom payload through one index. Attach debug names and source locations through cold side tables.

## Lifetime classes

| Value | Created | Must be released | May cross worker boundary |
|---|---|---|---|
| Stack label buffer | builder call | caller scope | no |
| Retained text | successful staging | last retained version | immutable handle only |
| Gesture samples | captured interaction | cancel or end | copied trace only |
| Decode job | admission | worker exit and delivery cleanup | yes |
| GPU staging slice | command preparation | cancellation or completion | backend-owned |
| Semantic snapshot | commit | final native reader | immutable snapshot only |
| Captured exit layer | transition start | terminal frame retirement | explicit resource reference |

When a component unmounts, its semantic owner may disappear immediately, its worker may still be unwinding and a captured texture may still be visible. A single destructor cannot safely free all three synchronously. Logical disposal severs future access. Physical reclamation waits for the relevant owner.

## Memory pressure and fairness

Set a configurable soft budget for each major cache. Reserve capacity for essential text and focus indications. Use a shared governor to prevent independent caches each consuming the whole machine. Eviction ranks unused, reproducible and expensive-to-retain items ahead of content currently being displayed. Pinning is a correctness rule. When pressure exceeds the hard budget and everything is pinned, degrade optional quality or postpone work. Do not invalidate a texture the GPU is sampling.

[Rune's lazy texture initialization](../.ref/rune/crates/rune-gpu/src/lazy_init.rs) is a useful example of tracking initialization per subresource. In zer0's first backend clear every resource that might be partially read before it is fully written. Only elide a clear when dataflow proves full coverage of the relevant region, mip and layer. A later partial upload cannot initialize unrelated pixels.

## Failure-atomic UI staging

Maintain a journal of new allocations, acquired references and deferred releases. Validate all parent ranges, child keys, property lengths and handler descriptors before publishing. No user callback runs inside the swap. After success transfer new resource ownership and drain old releases in an order that permits reentrancy only after the tree is valid. A failed build drops the staging journal in reverse ownership order.

Force failure at each acquisition point. For each failure compare the visible root, link counts, event destinations and retained bytes to a pre-operation snapshot. Then run a second successful mutation. A rollback that leaves a future allocation slot inaccessible is still broken.

## Independent evidence to demand

Use a slow reference map for property tests of store operations. Run Debug and ReleaseSafe, then compare stripped ReleaseFast behavior on the same generated traces. Capture peak memory by subsystem for 100, 10,000 and 100,000 nodes. If the 100-node case needs megabytes before any font or image is loaded, inspect initial pool capacities. If the largest case shows a single hot flag causing cache misses through a wide record, split that traversal into columns first.
