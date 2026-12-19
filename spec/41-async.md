# Structured concurrency, resources and cancellation

A search box illustrates why an async UI needs more than a callback. A user types “ru”, “run”, “rune”, closes the dropdown and immediately opens it for another repository. The worker can finish these requests in any order. The user expects results for the current repository, selection that never teleports and a quiet application after dismissal.

## Ownership tree

```text
Runtime
 ├─ persistent services
 │   ├─ font discovery
 │   └─ shared image cache
 └─ window 17
     ├─ workspace 89
     │   └─ document autosave queue
     └─ palette mount 301:7
         ├─ debounce deadline
         └─ query attempt 44
```

An autosave survives closing the palette. A cache decode can survive losing one subscriber if another still needs it. A query attempt belongs to the specific open session. Closing that session immediately invalidates delivery. A worker's memory remains owned until the worker actually exits. These are separate events.

## Zig execution model

The checked toolchain is Zig 0.17.1. In its installed `lib/std/Io.zig`, `Group.async` permits deferred execution, `Group.concurrent` has a failure channel, and `Group.cancel` waits for group tasks to finish. Do not put an arbitrary group join in the event handler that unmounts a subtree. Obtain real concurrency from a configurable executor or a bounded CPU pool. An embedding application can supply its own executor. Keep the UI code independent of the concrete scheduler.

A task group must have stable storage until all tasks relinquish it. A supervisor owns joins. During shutdown stop admissions, close producer channels in order and wake blocked consumers. A cancelled producer never needs a UI acknowledgment to release memory. In the absence of a concurrent executor, allow small explicitly cooperative jobs to yield at bounded checkpoints. Report unavailable capability for a blocking job rather than freezing input.

## Resource surface

```zig
const Query = struct {
    repo: RepoId,
    text: z.OwnedText,
    index_revision: u64,
};
const Results = z.SharedSlice(Match);

fn search(task: *z.Task, query: Query) !Results {
    var out = task.list(Match);
    defer out.deinit();
    var cursor = try task.services.index.open(query.repo, query.index_revision);
    defer cursor.close();
    while (try cursor.nextBatch(128)) |batch| {
        try task.checkpoint();
        try rank(batch, query.text.bytes(), &out);
    }
    return try task.freeze(Match, out.items());
}

const hits = try scope.resource(.matches, .{
    .input = query,
    .start = search,
    .policy = .latest,
    .debounce = .ms(90),
    .keep_previous = true,
});
```

A declaration registers a desired request. No IO starts while constructing speculative UI. The runtime diffs accepted declarations, admits a task when the debounce fires and publishes a resource revision on completion. A request key includes repository and index revision. A retained previous result belongs to the same visibility domain. Never display a previous account's data while another account loads.

## Resource states

```zig
pub fn Load(comptime T: type) type {
    return union(enum) {
        idle,
        pending: RequestId,
        ready: T,
        refreshing: struct { old: T, request: RequestId },
        failed: struct { reason: Failure, previous: ?T },
    };
}
```

Cancellation from supersession need not flash an error. An explicit user cancel can return to previous or idle. A retry issues a new attempt even when the input is unchanged. A failure is data a view can render. Keep a debug chain separately from the localized description.

| Policy | Example | While already running | Completion rule |
|---|---|---|---|
| Latest | search | cancel or supersede old | deliver matching attempt only |
| Serial | ordered document patches | enqueue to bounded FIFO | preserve order, stop on conflict |
| Join identical | image decode | attach another subscriber | publish once to remaining owners |
| Ignore duplicate | submit button | preserve first attempt | expose busy until terminal |
| Parallel bounded | thumbnails | prioritize visible keys | apply independently by key |

## Delivery algorithm

A completion envelope carries owner generation, effect generation, attempt, input revision, outcome and destructor. The worker transfers ownership exactly once to a delivery channel. If enqueue fails it retains responsibility for destruction. The consumer checks all generations before touching any user object. Even a rejected envelope must be destroyed. A successful delivery becomes a normal model action. UI closures do not run on workers.

Reserve terminal delivery capacity when admitting a job. One option is a completion slot per admitted request plus a coalescible ready bitmap. Progress notifications may replace each other. Terminal values, cleanup and resource releases may not disappear under backpressure. A worker waiting to enqueue to a saturated UI queue while the UI waits for that worker is a deadlock. Exercise it with queue capacity one.

## Deterministic race test

Time 0 opens palette generation 7. At 90 ms attempt 44 starts. At 101 ms typing supersedes it. At 191 ms attempt 45 starts. At 195 ms the old palette disappears. At 196 ms slot 301 is reused as generation 8. At 200 ms attempt 45 returns success despite cancellation. At 201 ms attempt 44 returns an error. At 210 ms the new query succeeds. Only the last value can be shown. Assert three payload destructions after final disposal and zero stale announcements.

## Persistence and optimistic actions

An optimistic favorite toggle uses a local sequence and previous committed value. Publish immediately, mark pending, then accept an acknowledgment only if it corresponds to the expected operation. A newer local edit prevents an old error rolling back that edit. Reconcile against an authoritative snapshot on conflict. A durable save task should belong to an application-owned document service, not a tab view. The framework supplies lifetimes and delivery, leaving domain conflict policy to the application.

[Compose effect lifetimes](https://developer.android.com/develop/ui/compose/side-effects) are a useful contrast for keys and cleanup. Zer0 additionally separates logical disposal from joining and freeing native worker resources.
