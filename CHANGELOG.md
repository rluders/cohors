# Changelog

The changelog and the public-surface promise start with the first tagged release, `0.1.0` (ADR-023).

## Unreleased

- **Scale report (M7-05).** 5,000 and 10,000 units measured for the simulation tick and the 2D/3D
  MultiMesh presentation on the shared build VM (headless): tick p95 32.2 ms at 5k (budget 33.3 ms) and
  76.0 ms at 10k (report only). Frame cost, GC, and the reference hardware are not yet measured. Console
  support is **deferred**: no console export was validated.
  [Report](docs/performance/scale/README.md).
