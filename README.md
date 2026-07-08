# bulletin

Single-slot ambient operator note for a swarm's agents.

## Two planes

- **Write (this object):** `set` / `clear`, gated by `trusted_sources` —
  **fail closed** when unconfigured (this is a prompt channel into every
  agent's turns). `status` is an open read.
- **Read (your host's hot path):** call `Genswarms.Bulletin.apply_to(text)`
  in your session runtime's turn assembly — a `:persistent_term` read, no
  object round-trip. Prepend to every USER turn (fresh and ongoing) so
  agents learn announcements on turns that were going to happen anyway.
  Record the RAW turn text in your memory layer, never the decorated text.

## Config

- `trusted_sources` — object names allowed to write. nil ⇒ writes refused.
- `default_ttl_seconds` (3d) / `max_ttl_seconds` (14d).
- `store` — optional: `enabled?/0`, `save_bulletin/1` (map or nil),
  `load_bulletin/0`. Absent ⇒ ephemeral (a restart drops the note).

## Cost model

The note rides EVERY turn while active: keep it short, let it expire, one
slot only. `apply_to/2` is a safe passthrough when nothing is set.
