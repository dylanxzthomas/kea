# ANT final prospectus annual revenue route

The authenticated owner endpoint is `GET /owner/v1/annual-report?symbol=ANT`. An available response has exactly `schema_version` (`ant-prospectus-annual-v1`), `symbol` (`ANT`), `cik` (`0002130357`), `status` and `report`.

| Report field | Value |
| --- | --- |
| `accession`, `original_url` | Exact final SEC accession and bound primary HTML URL |
| `filed_at`, `retrieved_at` | Original SEC filing date and source body retrieval timestamp |
| `currency`, `accounting_basis` | `USD` and `US GAAP` |
| `current`, `prior` | Exact `period_start`, `period_end` and full-USD decimal-string `value` for FY2025 and FY2024 |

The combined runtime reads `ant-prospectus-annual-v1.json` from its existing private SEC cache directory. The standalone owner server accepts `--annual-report-directory` for an explicit private directory. A missing receipt returns HTTP 200 with `status: unavailable` and `report: null`. An unsafe or invalid receipt returns HTTP 503. The route reads at most 4 KB from disk. Reads preserve the original source clock and make no network, model or ledger call.

The operator can explicitly prepare a receipt in a canonical owner-only directory with mode `0700`. Set the existing genuine operator identity in `SEC_USER_AGENT` before invoking preparation. The directory must exist and have no annual-report receipt already.

```sh
python3 -m backend.owner_annual_report \
  --directory /ABSOLUTE_PRIVATE_STAGE \
  --prepare --filing-id sec:0002130357:0001628280-26-074944
```

Staging reads one bounded SEC submissions snapshot and its exact final primary using the [prospectus parser](ANT-PROSPECTUS-REPORT.md). The normalized receipt retains the original SEC publication time plus the acquired body's SHA-256 and a checksum over the receipt. The writer publishes a `0400` single-link file atomically without replacing an existing receipt. The checksum detects corruption, and the private path controls who may supply or replace files.

To check a staged or installed receipt, run the command with only `--directory`. To install an already prepared receipt, use a canonical existing private destination with an empty annual-report slot. Installation verifies the source file, preserves its original bytes and times, and makes no SEC request.

```sh
python3 -m backend.owner_annual_report \
  --directory /ABSOLUTE_PRIVATE_RUNTIME_SEC_CACHE \
  --install-from /ABSOLUTE_PRIVATE_STAGE
```
