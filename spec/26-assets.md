# Asynchronous assets and background work

Separate source bytes, decoded representation, GPU residency and visible subscriptions. A resource key includes source identity, revision, target decode dimensions, color policy and relevant variant. A worker returns immutable data and the request generation. It never mutates the tree or submits GPU work directly.

## State machine

Unrequested → queued → decoding → ready on CPU → upload scheduled → resident. Failure stores a diagnostic and a retry policy. Invalidation increments generation. A late completion may populate a shared cache if still valid for its source, but cannot overwrite a new mount or older selection. Deduplicate requests and cancel obsolete jobs when their last useful consumer leaves.

Schedule visible icons and thumbnails first. Bound queued bytes, concurrent decodes and upload bytes per frame. Reserve capacity for small interactive assets during large downloads. Reject overflow in width × height × channels before allocation. Enforce maximum decoded pixels, vector complexity, animation frame count and nesting depth. External document resources require an application-provided resolver.

## Working-set example

7,300 RGBA thumbnails at 256² would occupy about 1.78 GiB before mipmaps and staging. A visible plus overscan set of 96 occupies 24 MiB at that size. Decode to requested scale and retain compressed originals or file identities outside the resident set. Baseline reference budgets must be tunable. Measure CPU and GPU residency separately.

## Verify

Scroll forward, reverse, change scale, replace a source at the same path and close the window during decode. Assert no stale image flashes, bounded cancellation latency, no worker holding a dead window and no synchronous file reads on the paint path. Include corrupted input and a decoder returning partial output.

## Further design work

- [41 · Structured concurrency, resources and cancellation](41-async.md)
- [48 · Layout execution, adaptive composition and long lists](48-layout-engine.md)
