# Validation summary

Sample file: `validation_sample.csv` (60 rows). API: `https://iris-api.circle.com`.

| Stratum | Rows | AGREE | DISAGREE | MISSING_FIELDS | API_NO_DATA | INFO | SKIPPED |
|---|---|---|---|---|---|---|---|
| exception_data_incomplete | 7 | 0 | 0 | 0 | 7 | 0 |
| exception_overdue_unclaimed | 3 | 0 | 0 | 0 | 3 | 0 |
| matched_confirmed | 30 | 30 | 0 | 0 | 0 | 0 |
| matched_inferred | 20 | 20 | 0 | 0 | 0 | 0 |

**Matching method verified on this sample: YES**

Gate rule: at least one confirmed match is sampled, and every confirmed and inferred match in the sample has an API answer whose nonce, amount and fee agree, with every field present on both sides. Missing data counts as a failure, not a pass. Unresolved and exception rows are reported for reading only.

This is an automated cross-check against Circle's API, not an independent human audit.
