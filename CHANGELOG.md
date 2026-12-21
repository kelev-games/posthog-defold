# Changelog

## Unreleased

- Pause capture and delivery during eligibility checks with `paused = true`
  or `client:pause()`. Resume for the same SDK installation after approval.
  Existing games retain their current behavior.
- Inspect local queue depth, batch attempts and coarse response counts
  with `client:delivery_stats()`.

## 0.4.0

Initial public distribution of the community SDK. Includes anonymous event capture, a persistent offline queue, gzip batching, consent controls, remote feature flags, and explicit experiment exposure. [API reference](README.md#api)
