# Reading the Coffee evidence

Transcribed from the two user-supplied screenshots. These are author-reported observations, not locally reproduced. No Coffee source was used. Keep this page as a baseline for questions, not an architectural description.

## Found’er comparison

| Metric | Coffee | GPUI |
|---|---:|---:|
| External crates | 0 | 339 |
| Application lines | 226 | 1,238 |
| Cold build | 1.43 s | 19.82 s |
| Clean release | 4.86 s | 34.26 s |
| Edit to pixels | 310 ms hot reload | 1.17 s |
| Release binary | 960 KB | 9.8 MB |
| Target folder | 107 MB | 2.1 GB |
| Launch to interactive | 104 ms | 197 ms |
| Idle with images | 45 MB | 751 MB |
| Scroll CPU/frame | 72 µs | 1.13 ms |
| Heap allocations while scrolling | 0 | 4,381 |
| Idle tick | 0 Hz | 60 Hz |

Allocation interval is unspecified. The GPUI idle result describes the demonstrated app. It does not establish a fixed tick rate for every GPUI app.

## Image shelf comparison

Reported Apple M6, 5K Retina, 120 Hz, three interleaved rounds, Coffee 530890eb and Rune dev 5a5f8fa6. Both at rest reportedly 0 Hz. Local Rune is a different revision.

| Metric | Coffee | Rune |
|---|---:|---:|
| External crates / proc macros / build scripts | 0 / 0 / 0 | 131 / 9 / 31 |
| Application lines | 429 | 873 |
| Incremental / edit to pixels | 0.20 / 0.60 s | 0.58 / 1.60 s |
| Clean debug / release | 7.6 / 16.5 s | 31.7 / 150.2 s |
| Stripped size | 2.01 MB | 21.2 MB |
| Release / debug build disk | 27.5 / 421 MB | 778 MB / 2.83 GB |
| Base / shelf / churn RAM | 41 / 99 / 61 MB | 76 / 193 / 428 MB |
| Per-frame heap scroll / typing / list | 0 B | 85 KB / 35 KB / 2.15 MB |
| First GPU frame | 60.9 ms | 123.3 ms |
| Scroll p50 / p99 | 55 / 215 µs | 648 µs / 4.31 ms |
| Typing / resize / dense grid | 8.2 / 35.9 / 28.5 µs | 241 µs / 3.78 ms / 10.7 ms |

The footnote reports an alternate Rune profile at 69.2 s and 18.9 MB. Record shipping and matched optimization profiles. The visible reply describes CPU startup before GPU handoff. Measure both. Zero external crates does not imply zero OS libraries, native code or build tools. No direct comparison is possible until workloads, assets and measurement scopes are available.

## Further design work

- [54 · Architecture choices with reversal criteria](54-decision-tests.md)
- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
