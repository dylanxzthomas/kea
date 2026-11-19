# Indexed-source selection implementation

November 19, 2026. Branch `gpt/indexed-source-selection-18`, base `10c3edd`. Implements explicit `extractive-draft-v3` / `research-core-v4` with frozen contiguous source segments, exact integer range resolution and bounded v2-equivalent expansion. Interface and replay rules: `docs/INDEXED-SOURCE-SELECTION.md`.

The immutable original packet/source text/permissions/facts/calculations/unknowns are preserved. Only the model input projects each excerpt once into compact indexed segments with an explicit projection marker and original packet hash. Current output citations select source/version/start/end; they never carry a copied quote. Resolved quotes are <=2,000 characters, resolved model-output JSON <=8,000 and <=the configured attempt output bound before ordinary validation. Raw selections remain provenance. Legacy v1/v2/v3 policy replay and original IDs are preserved; current HTTP rejects quoted-schema downgrades without refund/retry. Native model changes only add exact v4 to the approved policy whitelist.

Checks:

- **444 Python tests passed**, including 12 new indexed catalog/core tests: frozen deterministic boundaries/tie-breaks; exact Unicode/CRLF/whitespace concatenation; long lines and source bounds; malformed/boolean/out-of-range/version/hash selections; complete original-packet reconstruction; no raw mutation; global/attempt expansion rejection after correct usage settlement; actual fake-HTTP/current-schema → core → SQLite reopen → owner projection; original three policy IDs independently generated with pre-index `10c3edd` and reopened unchanged; both quoted HTTP downgrade shapes rejected without repair/refund.
- **7 unchanged public v1 contract fixtures passed**.
- **67 native owner Foundation checks passed**, including exact v4 support, prior v1/v2/v3 acceptance and unknown/nonexact policy rejection.
- Existing optional reasoning-effort/request-cost/default-limit tests pass. Capacity fixture is now exactly **15,000** characters using synthetic padding, retaining all 6K source/six facts/three calculations/nine limitation notes. Default 12K blocks before reserve/transport; explicit 16K accepts one fake transport within the same cost preflight; oversized/underpriced requests never reach transport.
- `git diff --check` passed.

Independent review agent's actual-source feasibility report is commit `1df5842`: stable 2,337-character prompt; full ANT/TSM input **13,226 / 14,931 characters**, byte-exact original reconstruction, no real-data/unknown pruning, representative selected quotations and resolved responses within bounds. This lane did not fetch or call those sources/models. Segment granularity can include surrounding text and an already truncated acquired tail; selection does not silently supply missing context or establish semantic quality.

Changed code: new `source_segments.py`, scoped `research.py` protocol/policy/projection/resolution, current provider schema requirement and exact native owner policy whitelist. Tests adapt current HTTP fixtures to indices and keep historical v2 callbacks explicit, rather than pretending they are current provider calls. No generator, shared source/window, publication, permissions, storage schema, budget, provider pricing/defaults or UI code changed.

No actual API key, credential directory, private operator database, paid inference/source acquisition, human review receipt, publication or deployment. Root owns integration, service restart and actual model usefulness evaluation.
