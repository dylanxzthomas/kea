# Fractional private-save regression

November 19, 2026. Test/docs only, branch `gpt/fractional-owner-save-15`, base `a1c8b6d`. Root's changed `OwnerResearchPersistence.swift` and current Store were copied read-only to temporary compile inputs; no root or App file was edited in this lane.

**61 Store/bootstrap/persistence checks passed**, including nine added regression checks:

- An owner draft inspected at `.250` and saved at `.500` in the same second passes actual `OwnerResearchStore.save`, file persistence and new Store initialization. The exact `.500` Date and `.250` draft survive, the draft remains available, and no recovery warning/copy is created.
- The produced file is version 2 with the exact numeric save timestamp, independent of the shared ISO8601 encoder's fractional truncation.
- An authored valid version-1 file using its original ISO date loads without inventing lost precision. The next real save migrates the envelope and both save clocks to numeric version 2. Both the unchanged legacy timestamp and newly saved snapshot survive another restart.
- Existing corrupt/future-version-999 tests still run and preserve exact original recovery bytes.

Persistence input SHA-256: `7aed34478ebb0e1f0927437e3643c782ca259fa57401446fe558c7b4dac96974`, matching root at verification. The existing fixture generator supplies fictional bounded source packets through backend save/reopen; fractional inspection time is a legitimate read-time field independent of the immutable generation version. No source/model/network/key/operator/private database/UI work occurred.

Compiled with the documented `owner_store_check.swift` Foundation command, substituting the two read-only temporary root input copies. `git diff --check` passed. No additional verified bug was found. Root owns the persistence fix, real HTTP rerun and UI acceptance.
