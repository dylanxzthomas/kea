"""Where the ported pipeline keeps its working files (documents, notes, cached steps).

`configure` must run before the pipeline modules are imported, because they bind
their folders at import, as the lab's did. Static assets ship beside this file."""
from __future__ import annotations

import os
from pathlib import Path
import tempfile

ASSETS = Path(__file__).resolve().parent / "assets"
LAB = Path(os.environ.get("KEA_ANALYST_PIPELINE_DATA") or (Path(tempfile.gettempdir()) / "kea-analyst-pipeline"))


def configure(data_dir) -> None:
    global LAB
    LAB = Path(data_dir)
    LAB.mkdir(parents=True, exist_ok=True)
