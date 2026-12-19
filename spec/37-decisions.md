# Decision register and grounds for revision

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

Every entry is a proposal. Reviewers can accept the product goal while changing an implementation choice.

| ID | Initial choice | Main cost | Reopen when |
|---|---|---|---|
| D01 | Zig-first public API | no direct GPUI compatibility | migration becomes a concrete requirement |
| D02 | keyed retained mounts with transient builders | identity bookkeeping | list churn or code complexity dominates measured workloads |
| D03 | one UI owner and independent dirty stages | long handlers can stall motion | controlled UI stalls visibly disrupt a flagship flow |
| D04 | SDL3 host and GPU via private adapter | binary and abstraction overhead | native parity spike fails or profiling identifies driver boundary |
| D05 | offline shader translation | compiler tooling and artifact maintenance | parity suite diverges on production targets |
| D06 | shared shaping plus platform font discovery | dependencies and platform differences | corpus shows native fidelity regressions |
| D07 | scoped generational resources | more explicit lifetimes | no change without equivalent stale-handle guarantees |
| D08 | small CPU reference renderer | duplicate math maintenance | extend to shipping fallback only with a measured need |
| D09 | asset reload before live code replacement | slower code feedback | edit-to-display profile identifies restart as dominant |
| D10 | narrow flagship slice before broad widgets | early rework | reusable primitives are validated sooner than expected |

## Major risks

The largest risks are native input correctness, shader divergence, hidden resource growth and an API that requires private workarounds. Keep a reproduction project for each. A local backend can look perfect while presentation on another platform is broken. Never mark a platform verified by translation or cross-compilation alone.

## Dependency and asset rule

References are research inputs. Keep their trees out of package manifests, release archives and build paths. Before adopting a dependency record its exact revision, license, build options, transitive inputs, required notices and replacement path. Preserve provenance for any directly reused code. Original showcase illustrations and test fonts need redistribution rights. Maintain separate totals for Zig packages, system libraries, build-only tools and bundled code.

## Further design work

- [54 · Architecture choices with reversal criteria](54-decision-tests.md)
