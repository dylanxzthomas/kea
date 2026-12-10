"""Shared immutable SEC metadata acquisition receipt; no I/O or CLI identity.

Design: docs/design/data-sources.md
"""
from dataclasses import dataclass


@dataclass(frozen=True)
class SubmissionsSnapshot:
    """Original metadata clock plus proven origin of this bounded retrieval."""
    payload: dict
    retrieved_at: str
    acquisition: str


