# Changelog

Package `genlayerlabs/bulletin` (module `Genswarms.Bulletin`), published from
this repo's tags — repo tags and package versions track 1:1 (`v0.1.0` ⇒
`bulletin@0.1.0`).

## 0.1.0 — repo tag `v0.1.0` (2026-07-08)

New package: single-slot ambient operator note for a swarm's agents.

- Write plane (object): `set` / `clear` gated by `trusted_sources`,
  **failing closed** when unconfigured — a deliberate divergence from the
  tips package's fail-open back-compat default, because a bulletin is a
  prompt channel into every agent's turns. `status` is an open read. TTL
  default 3d, max 14d, expiry checked at read.
- Read plane (host hot path): `Genswarms.Bulletin.apply_to/2` /
  `current/1` over `:persistent_term` — hosts prepend the active note to
  every user turn with no object round-trip; safe passthrough when unset.
- Optional injectable store (`enabled?/0`, `save_bulletin/1`,
  `load_bulletin/0`): write-through + init rehydrate. Absent ⇒ ephemeral.
