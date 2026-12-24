# Validation results

What was and was not done, stated plainly. No independent human audit and no manual spot checks
were performed.

## 1. Local logic tests

`pytest -q tests`: 49 passed (reported by the development assistant for revision 4). The tests use synthetic logs only. The final reviewer did not rerun the suite because its dependencies were not installed.

## 2. Circle API cross-check (7-day run, burns 2026-12-14 to 2026-12-21 UTC)

The validation script checked a 60-row sample against `https://iris-api.circle.com` on 2026-12-24:

| Stratum | Rows | AGREE | DISAGREE | Missing data |
|---|---|---|---|---|
| matched_confirmed | 30 | 30 | 0 | 0 |
| matched_inferred | 20 | 20 | 0 | 0 |

All 50 sampled pairs agree with Circle on nonce, amount and fee. A GPT reviewer separately compared
the 50 pairs with the exported API responses and found them all in agreement, with no missing
fields (an AI-assisted check). The raw outputs are kept in
`results/7d-2026-12-14_to_2026-12-21/original-evidence/`.

The 10 exception rows in the sample (7 unmatched mints, 3 overdue burns) are reported for reading
only and are not part of the gate. In the revision 3 run, one of them returned API_NO_DATA. The
validator had queried Circle by a content-based candidate burn that was not the true source
(`docs/EXCEPTION_REVIEW.md`). Revision 4 looks mint-side exception rows up by their destination
nonce instead.

**Revision 4 live validation completed on 2026-12-24.** The final exported sample and API responses contain 60 aligned rows. All 50 matched rows agree on nonce, amount and fee, with no missing fields; all returned HTTP 200 and status complete. All 10 exception requests returned information (not matching-gate passes), including seven mint-side requests by nonce and three overdue burns by source transaction.

| Stratum | Rows | AGREE | DISAGREE | MISSING_FIELDS | API_NO_DATA | INFO | SKIPPED |
|---|---:|---:|---:|---:|---:|---:|---:|
| exception_data_incomplete | 7 | 0 | 0 | 0 | 0 | 7 | 0 |
| exception_overdue_unclaimed | 3 | 0 | 0 | 0 | 0 | 3 | 0 |
| matched_confirmed | 30 | 30 | 0 | 0 | 0 | 0 | 0 |
| matched_inferred | 20 | 20 | 0 | 0 | 0 | 0 | 0 |

**Matching method verified on this sample: YES.**

The final AI-assisted evidence review compared every sampled matched nonce, amount and fee directly in the exported CSVs. All seven destination mint hashes also agree with Circle. Four of five historical content candidates agree with Circle's source; the 0.50 USDC candidate does not, as expected. It remains explicitly a candidate, not a confirmed source. No new live API calls or manual explorer checks were performed by the final reviewer. The final outputs are in the run folder (`validation_sample.csv`, `validation_results.csv`, `validation_summary.md`); original revision 2 evidence is retained separately.

## 3. Exceptions

All 10 exception rows were reviewed by AI-assisted lookups of Circle's API and Etherscan
(`docs/EXCEPTION_REVIEW.md`, `results/…/exception_review.csv`). The 7 mints settled from burns
made before the searched range. The 3 overdue burns are attested and not yet redeemed, with no
expiry. None is a mismatch, and none shows lost funds.

## 4. Manual spot checks

Not performed. The runbook lists them as optional. If they are done later, record each one here
with the transaction hashes and what was compared.

## 5. Decision

- [x] At least one confirmed match sampled
- [x] Every sampled confirmed and inferred match agrees with Circle on nonce, amount and fee
- [x] Every in-scope exception has an explained reason (AI-assisted review)
- [x] Revision 4 validator summary pasted above
- [ ] Manual spot checks (optional; not performed)
- [ ] 30-day run: not approved; out of scope for publication
