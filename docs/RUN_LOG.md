# Run log

Project scope: 7-day portfolio run, BigQuery sandbox only; reported infrastructure spending $0. Founder-time cap: 12 hours. Exact founder hours were not recorded; cap compliance is not independently established.

## Query budget (December 2026)

Planning allowance 1,000 GB · reserve 300 GB · planning ceiling 700 GB · single-query stop 400 GB.

Reported dry-run estimates before extraction:

| Query | Estimate (GB, approximate) |
|---|---:|
| 01_freshness_and_gaps | 0.52 |
| 02_extract_ethereum | 62.91 |
| 03_extract_arbitrum | 89.78 |
| **Total planned** | **153.21** |

## Actual processing and rows

Execution details below are from the founder's reported BigQuery results, not an independently retrieved billing log. Unknown actual byte counts are not replaced with estimates.

| Date | Query | Reported actual processing | Result |
|---|---|---|---|
| 2026-12-24 | 00_schema_check | Not recorded | 62 schema rows |
| 2026-12-24 | 01_freshness_and_gaps | 115.31 MB + 2.72 KB | 48 chain-day rows; zero observed missing block numbers |
| 2026-12-24 | 02_extract_ethereum | Not recorded | 104,932 event logs |
| 2026-12-24 | 03_extract_arbitrum | Not recorded | 247,374 event logs |
| 2026-12-24 | 04_decode | 111.97 MB + 204.26 MB + 888 B | 4 statements succeeded |
| 2026-12-24 | 05/06/07 and review reruns | Not recorded | final 31,353 classified records, including 1,363 in-scope burns |

The cumulative *actual* bytes cannot be reconstructed exactly from these reports. No further extraction was performed for the subsequent revisions; classification and export queries used the small local BigQuery tables. The 30-day run was not performed.
