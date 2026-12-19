# Mount identity, state and transactions

Use a slot index plus generation for every externally held node ID. Include a window namespace in routed handles. On destruction invalidate generation before executing cleanup. Retire a slot on generation wrap. No pointer into a resizable pool survives a public call.

Sibling identity is (parent mount, local key, component kind). Keys are numeric IDs or interned strings compared for equality after hashing. Source locations can tag diagnostics but cannot distinguish repeated items. Positional keys are permitted for static child sequences only.

## Reconcile one dirty scope

1. Match the common prefix. For the unmatched suffix build a reusable key-to-slot index when a linear scan would be expensive.
2. Reject duplicate keys with paths to both declarations. Changing kind replaces a mount even if the key is unchanged.
3. Stage property edits and a new child order. Preserve state across reorder. Reparenting creates a new mount unless explicitly transferring application-owned state.
4. Validate allocations and references, then atomically publish the new topology and subscription sets. Roll back staged resources on failure.
5. Cancel departing capture and composition, unlink subscriptions, retire old mounts and queue cleanup. Immutable exit visuals may outlive a mount but cannot take input.

## Dependency tracking

Record signal versions during each successful build. Replace the read set only at commit, so a failed conditional branch cannot unsubscribe the live UI. Coalesce repeated writes in one event transaction. If a parent consumes a pending child rebuild, clear the child ticket only for the version it built. Reject recursive derived reads with a cycle path.

A failed UI commit retains the previous scene and queues a bounded retry. Revalidate every action against the newer model before dispatch. Application side effects already committed by an event are never replayed. Action targets must revalidate model IDs.

## Tests

Reorder A/B/C to C/A/B while B has composing text. Verify caret and composition survive. Replace B with a different kind and deliver a late async result. Drop it. Inject OOM at each staging allocation and compare old tree, subscriptions and retained byte counts.

## Further design work

- [40 · Incremental computation from first read to disposal](40-reactivity.md)
- [53 · Internal representation, cost model and the limits of cleverness](53-internals.md)
