"""Explicit owner-triggered SEC metadata reads, separate from stored research.

No research database, source-body, provider, budget or publication capability.

Design: docs/design/data-sources.md
"""
import threading

from .disclosure_check import DisclosureCheckConfig, check_disclosures


class FilingCheckUnavailable(ValueError):
    """Raised when the owner filing check is not configured."""
    pass


class FilingCheckBusy(ValueError):
    """Raised when another filing check is already running."""
    pass


class OwnerFilingChecker:
    """One in-flight manual metadata operation across all owner requests.

    The injected SEC client retains the existing per-client throttle/cache. The
    disclosure service supplies the aggregate acquisition deadline. Construct
    this capability only with explicit server-side SEC configuration.
    """
    def __init__(self, sec_client, *, source_basis):
        # Validate the immutable basis without acquiring any source.
        DisclosureCheckConfig(("NVDA",), source_basis)
        self.client, self.source_basis = sec_client, source_basis
        self._inflight = threading.Lock()

    def check(self, symbols):
        """Run one SEC metadata check for the given symbols; only one check runs at a time (else FilingCheckBusy)."""
        config = DisclosureCheckConfig(tuple(symbols), self.source_basis)
        if not self._inflight.acquire(blocking=False):
            raise FilingCheckBusy()
        try:
            # No baseline is accepted from the network. Native clients compare
            # successful exact IDs with their own bounded previous snapshot.
            return check_disclosures(config, sec_client=self.client)
        finally:
            self._inflight.release()
