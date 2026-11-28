---
name: integrate-posthog-defold
description: Add or troubleshoot the Kelev Games PostHog SDK in a Defold game, including event capture, player consent, cached flags and explicit experiment exposure.
---

Work in the consuming game. Inspect its library dependencies, analytics owner,
measurement preference and build configuration before changing them. Use the
SDK version the game has selected. For a new integration, the SDK's
[quickstart and API](https://github.com/kelev-games/posthog-defold#install)
give the stable and versioned dependency URLs, project token and regional hosts.
Use the documentation at the installed tag when the API differs.

Route capture, flag evaluation and delivery through one owning script per save
scope. Drive the client with that script's `update()`. Reuse the game's
existing measurement preference. For consent-first games, suppress flag
preloading and restore the saved choice before driving delivery. Handle a
failed consent write explicitly. The [game integration guide](https://github.com/kelev-games/posthog-defold/blob/main/docs/game-integration.md)
shows the message flow and restart behavior.

For experiments, read the cached assignment, apply it in the game, then expose
the applied variant. Keep fallback gameplay functional when flags are missing.
To verify delivery, distinguish local queue acceptance from receiver confirmation.
For an authorized development-project check, match the event and installation
in PostHog Activity. Use a local receiver for credential-free testing.
