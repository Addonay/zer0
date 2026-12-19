# Performance contract and comparison protocol

All figures here are hypotheses. No library benchmark has been run. The supplied Coffee screenshots describe two distinct applications. Keep their cohorts separate. A first CPU frame, first GPU frame, first visible useful frame and first responsive interaction are distinct clocks.

## Initial targets

| Workload | Goal | Required evidence |
|---|---|---|
| Quiescent visible window | 0 periodic library frames or polling timers in 30 s | host wake trace, blinking caret disabled |
| Warm fixed list | 0 backing allocator calls across 10,000 frames | allocator hooks plus scratch bytes |
| Warm image shelf | median UI CPU under 100 µs, p99 under 500 µs | stated viewport, hardware, visible range and residency |
| Display at 120 Hz | p99 end-to-end frame service under 8.33 ms on baseline scene | presentation intervals and missed opportunities |
| Minimal app | under 2 MiB stripped, under 30 MiB private resident idle | shared libraries, embedded fonts and assets itemized |
| Local view edit | under 500 ms to displayed change | watcher timestamp through presented frame |
| Minimal clean build | debug under 5 s, optimized under 20 s | warm dependency cache and fully cold results separated |
| Startup | first useful frame under 75 ms | process launch trace, first GPU frame also logged |

Select and record baseline hardware before interpreting failures. A 240 Hz panel offers about 4.17 ms per refresh. CPU, queue, compositor and GPU work overlap. Never infer input latency by summing unrelated percentiles.

## Runs

Pin revision, compiler, flags, backend, OS, driver, power mode, scale, framebuffer, fonts, assets, cache policy and scripted inputs. Verify matching images and functionality before timing. Interleave framework order across at least five rounds. Use independent launches for startup. Publish sample counts, median, p95, p99 and worst stalls where sample count supports them. Keep cold misses, steady state and pressure tests separate. Do not silently exclude setup that a user experiences.

Start CPU timing before dispatch and end after submission. Split dispatch, update, layout, shape, paint, encode and blocking waits. Measure GPU timestamps asynchronously where available. Record upload bytes, triangles, passes, atlas occupancy, RSS, private memory, GPU residency, dependency count and build disk size. Report unavailable measurements explicitly.

## Guardrails

A profiler that samples every frame can create its own idle wakeups. Run the idle case with external observation too. A benchmark with preloaded thumbnails must not be compared with another doing live decode. Publish the complete application source including generated bindings and count handwritten application code separately. Record actual compiler caches removed. Never clear unrelated user caches for a benchmark.

## Further design work

- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
