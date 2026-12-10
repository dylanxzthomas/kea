"""The researched analyst job, ported from analyst-lab (see run.py).

Design: docs/design/analyst.md
"""
from __future__ import annotations

import os


def make_pipeline(budget, *, sec_client=None, cache_dir, today=None, transport=None, prices=None):
    """Configure the working folder first: the ported modules bind their folders at import."""
    from . import paths
    paths.configure(cache_dir)
    for name, value in getattr(budget, "document_settings", {}).items():
        os.environ.setdefault(name, value)
    from .run import Pipeline
    return Pipeline(budget, today=today, transport=transport, prices=prices)
