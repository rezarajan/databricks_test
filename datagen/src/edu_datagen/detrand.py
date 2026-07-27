"""Deterministic, keyed random sub-streams.

Rather than consuming one shared `random.Random` sequentially (which makes
`tick` unable to recompute a student's e.g. attendance propensity without
replaying the entire generation history), every per-entity random property is
derived from a fresh `random.Random` seeded by `(global_seed, *key_parts)`.
This means:

* `seed` and `tick` agree on a student's propensity/ability without shared
  mutable state.
* Unit tests can assert `rng_for(42, "x") == rng_for(42, "x")` byte-for-byte
  without touching Postgres.
"""

from __future__ import annotations

import random


def rng_for(seed: int, *parts: object) -> random.Random:
    key = f"{seed}::" + "::".join(str(p) for p in parts)
    return random.Random(key)
