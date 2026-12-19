# Storage, allocation accounting and failure

Accept a caller allocator at runtime startup. Wrap it in subsystem accounting in profiling builds. There is no hidden global page allocator in widgets. Record requested bytes, capacity, peak live bytes, allocator calls, resizes and remaps separately. Track library, application, foreign runtime and driver memory as distinct measurement boundaries.

## Pools and epochs

Use paged slots for long-lived mounts and compact columns for frequently visited bounds, flags and indices. Keep cold debug metadata outside hot loops. Start with ordinary arrays where measurement does not justify splitting data. A recycled slot must not retain callback pointers or stale subscriptions.

One CPU scratch arena per active turn resets after all transient descriptions have been consumed. GPU upload ranges are owned by submission serial and recycled only when the corresponding fence completes. CPU scratch reset is independent of device work. Debug poison reset memory. A lost device invalidates pending serials only after the backend has relinquished its resources.

## Warm-path definition

Prime fonts, working set of images, instance buffers and visible row slots. Mark an allocation epoch and replay a reversible scroll within this set. Require zero calls to backing allocators, report scratch bytes written and high water separately. Repeat across a cold boundary and record compulsory misses. Bump allocation inside an arena still counts as transient work. Do not advertise zero allocations by hiding requests behind a large reservation.

## Pressure

Set configurable soft and hard budgets for glyphs, images, layers and staging. On soft limit evict old unpinned entries. On hard limit refuse optional layers and lower image resolution before failing essential content. If all entries are pinned, defer uploads instead of waiting on the UI thread. Inject allocation failures during list growth, font fallback, device rebuild and shutdown. Teardown must release every owner even if cleanup cannot allocate.

## Further design work

- [53 · Internal representation, cost model and the limits of cleverness](53-internals.md)
- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
