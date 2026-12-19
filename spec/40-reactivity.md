# Incremental computation from first read to disposal

A signal library that wakes an entire application on any write defeats the purpose of a retained renderer. The relevant question is which result may now be wrong. The following protocol adapts the push-and-check idea described in [Leptos' reactive graph](https://book.leptos.dev/appendix_reactive_graph.html), the phase boundaries in [Compose](https://developer.android.com/develop/ui/compose/phases), and the stable snapshots required by [React's external store interface](https://react.dev/reference/react/useSyncExternalStore). These are separate inspirations. The graph and scheduling below are proposals for Zig.

## Objects

| Object | Stores | Can write? | When evaluated |
|---|---|---|---|
| Cell | immutable committed value, revision, subscriber list | transaction only | on publication |
| Memo | cached result, dependencies and their observed revisions, equality | no | first read after possible change |
| Binding | destination ID, property, adapter and phase | no | when its consuming phase needs it |
| Scope | keyed state, children, effect registrations, cancellation root | via messages | structural read invalidated |
| Effect | last committed dependencies and cleanup descriptor | enqueue later message | after publication |
| External store | producer snapshot plus monotonically increasing stamp | producer owns it | acquire once per transaction |

Do not implement every style value as a heap-allocated observable. A literal generates no edge. Store a compact source descriptor on a bound property. Deduplicate repeated reads by the same observer during one evaluation. Maintain backward links so disposal is proportional to the owner's subscriptions.

## Dirty does not mean changed

A source publishes a new version only when its equality says the result changed. A direct memo dependent becomes dirty. Downstream dependents become candidates for checking. When evaluating a candidate, recursively or iteratively validate each producer first. If every observed revision is still current, mark clean without invoking user code. Recompute otherwise. A memo that computes an equal result keeps its version but **must still publish its new dependency set**.

```text
price  ──► subtotal ─┬─► rounded label
quantity ─►          └─► qualifies for free shipping ─► badge visibility
currency ─────────────────► rounded label
```

Suppose subtotal changes from 57.00 to 57.20 and free shipping starts at 50.00. The predicate runs once. Its output stays true. The badge receives no style mutation, and the rounded label might also remain unchanged. Compare currency using fixed-point application values. The UI should not invent an epsilon for business state.

## Dynamic dependencies

```zig
fn visibleTitle(r: *z.Reads, p: TitleInputs) !z.Text {
    if (r.get(p.private_mode)) return .literal("Hidden");
    return r.get(p.document_title);
}
const title = try owner.memo(.window_title, inputs, visibleTitle);
try v.labelBinding(.title, title.readOnly(), .{});
```

When privacy becomes active, remove the dependency on the document title even if it was already the string “Hidden”. Turning privacy off must subscribe again. Merely returning the old memo object on equality would miss this. Test changing the underlying title while hidden and immediately after revealing.

## Diamond and cycle protocol

Let A feed B and C, and both feed D. An update transaction writes A twice and then a sibling source used by C. The observable value of A is the final write. Enqueue D at most once per evaluation wave. Before D runs, validate B and C against the same committed source set. D must not observe new B and old C. If a node marked evaluating is encountered again, abort the proposed evaluation with a cycle path. Resolve deep graphs with an explicit traversal stack.

Example at A=2, B=A+1, C=2A, D=B+C. Publish A=3 then A=4 in one write set. D moves from 7 to 13. A trace with D=9 or D=11 indicates a mixed snapshot. Cache reads by revision. A write that sets A back to 2 before commit must produce no observable change.

## Transactions and exception boundaries

1. Start from a committed model version. Reads inside an action first consult its pending write set. Any failure before the action seals drops these writes and queued commands.
2. Validate application invariants and reserve storage for publication. Swap committed model values as one revision. Queue external commands exactly once under their request IDs.
3. Prepare derived state and UI against that revision. Stage changed read sets, records, action bindings and semantic nodes. A build failure preserves the last coherent UI and keeps a ticket for the latest model revision.
4. Publish successful UI changes. Run cleanup for superseded registrations, then enter new effects. An effect can post a future action. It cannot restart the current commit.
5. If an external snapshot stamp changed during preparation, retry only the affected scope with a fresh coherent snapshot. Cap retries per turn and retain the previous output under continuous churn.

External initiation and view effects are different. Starting a save from an accepted action must not run again because layout retried. Starting a subscription for a newly visible panel must wait for a successful UI mount.

## Equality policies

Numbers use documented value equality. Geometry rejects nonfinite inputs. Normalize signed zero for canonical keys. Immutable strings may use interned identity or verified bytes. A mutable buffer pointer is never its own version. An expensive list comparison should be replaced by a model revision and a precise edit range. Custom equalities must be transitive and cannot read the graph. If equality itself dominates the update, expose its time in diagnostics.

## Storage experiment

Compare an inline two-edge representation with a pooled range for larger subscriber sets. A dependency edge needs target index, generation and reverse-link information. Store last-observed revisions on the reader side. Benchmark 50,000 rows with two bindings each, one theme source with 50,000 subscribers, 5,000 conditional dependencies flipping and a deep chain of 10,000 memos. Record memory, cache misses, visits, skipped evaluations and teardown. Include the cost of subscription removal. A fast initial graph that leaks edges when branches change fails.

## Multiple windows

An application cell can feed both windows. Each window owns its derived presentation and deadlines. Hiding one window does not freeze the shared model or block visible dependents. Mark a hidden window stale cheaply and reconcile against the newest revision on return. Keep model-owned services independent of visual lifetime. Test deleting the active workspace in window A while a hidden window B still refers to it.
