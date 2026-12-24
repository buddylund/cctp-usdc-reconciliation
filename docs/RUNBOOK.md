# Runbook (revision 4)

How to reproduce this project at zero cost: BigQuery sandbox (no billing account, no card),
Circle's public API, GitHub Pages. Founder-time cap: 12 hours in total, logged in
`docs/RUN_LOG.md`.

## Hard rules

- Never click **Upgrade**, **Activate full account**, **Enable billing** or **Start free trial** in
  Google Cloud. The sandbox cannot charge; those buttons make an account that can.
- **Dry-run first.** Before pressing Run, read the figure the editor shows at the top right
  ("This query will process X GB when run"). Write it in `docs/RUN_LOG.md` before running.
- **Budget (cumulative, per calendar month):** the sandbox allows 1,000 GB of query processing a
  month; at the limit queries fail, with no charge.
  - Reserve **300 GB** for corrections and reruns. Never plan past **700 GB** a month.
  - Any single query over **400 GB**: do not run it. Send me the figure.
  - Before running **any** extraction (01, 02, 03), dry-run **all three** and add them up. Run
    them only if the total is 700 GB or less **and** each is 400 GB or less.
  - Queries 00 and 04–06 read only metadata or your own small tables; still record them.
- Stop and send me the details if a column name differs from this runbook, a query errors, or
  anything asks for a card or billing.

## 1. Google Cloud: BigQuery sandbox (about 15 minutes)

1. Open https://console.cloud.google.com/bigquery signed in with your Google account.
2. If asked, accept the Google Cloud terms. Close any free-trial or billing banner.
3. Project picker at the top → **New project** → name `cctp-portfolio` → **Create**. Leave any
   billing account field empty.
4. Check that the **SANDBOX** label shows next to the project name in BigQuery.
5. Explorer panel → three dots next to the project → **Create dataset**: Dataset ID
   `cctp_portfolio`, Location type **Multi-region**, **US** → **Create dataset**.

## 2. Schema check (5 minutes, near 0 GB)

**+** (new tab) → paste `sql/00_schema_check.sql` → **Run**. Expected columns in both `logs`
tables: `block_timestamp`, `block_number`, `transaction_hash`, `log_index`, `address`, `topics`,
`data`, `removed`. In `blocks`: `block_number`, `block_timestamp`. If any differ, stop and send the
output.

## 3. Dry-run all three extractions before running any (10 minutes)

Paste each of `sql/01_freshness_and_gaps.sql`, `sql/02_extract_ethereum.sql` and
`sql/03_extract_arbitrum.sql` into its own tab, **without pressing Run**. Record the three
estimates and their total in the budget table in `docs/RUN_LOG.md`.

- Total 700 GB or less and each 400 GB or less → continue to step 4.
- Otherwise → stop and send me the three figures. Do not run any of them.

## 4. Run the extractions (about 30 minutes, mostly waiting)

Run `01`, then `02`, then `03`. After each, record the actual "Bytes processed" (Job information
tab) and the running total in `docs/RUN_LOG.md`.

From `01`'s result: save it as CSV to `results/<run folder>/freshness_and_gaps.csv`
(**Save results → CSV (local file)**). Note the last day on each chain and any row with
`missing_blocks` above 0. The common data cutoff is the earlier chain's last block.

## 5. Decode, match, classify (about 10 minutes)

1. Open `sql/04_decode.sql`. The default window is burns from 2026-12-14 to 2026-12-21 UTC.
   Leave at least 48 hours between `window_end` and the common data cutoff; if the data ends
   earlier, move both window dates back by the same amount (and `lookback_start` two days
   before `window_start`).
2. **Run** `04_decode.sql` (whole file). If it stops with "Window not covered", the window ends
   after the common data cutoff: move it back and rerun.
3. **Run** `05_match_classify.sql` (whole file).

## 6. Export the results (about 20 minutes)

Make the folder `results/7d-2026-12-14_to_2026-12-21/` (rename to match your window, and set the
same name in `index.html`, constant `RUN`). In `sql/06_outputs.sql`, highlight one query at a
time, **Run**, and **Save results → CSV (local file)** using the name in its header comment:
`daily_summary.csv`, `status_summary.csv`, `settlement_stats.csv`, `fees.csv`,
`exceptions_summary.csv`, `exceptions.csv`, `validation_sample.csv`, `run_metadata.csv`.

`exceptions.csv` is capped at 2,000 rows. `run_metadata.csv` records the total, exported and
truncated counts, and `exceptions_summary.csv` has the full counts by status. Never describe
`exceptions.csv` as the complete list when `exceptions_truncated` is above 0.

## 7. Validate against Circle's API (about 15 minutes)

In PowerShell, from the repository folder:

```powershell
python scripts\validate_sample.py results\7d-2026-12-14_to_2026-12-21\validation_sample.csv
```

It writes `validation_results.csv` and `validation_summary.md` next to the sample. Optional:
open a few confirmed pairs and the exceptions on Etherscan and Arbiscan (links are in the
dashboard). Record in `docs/VALIDATION.md` only checks you actually did.

**Gate for the 30-day run:** the summary says "Matching method verified on this sample: YES".
That requires at least one confirmed match sampled, and every sampled confirmed **and** inferred
match agreeing with Circle's nonce and fee. Missing API data (API_NO_DATA) fails the gate; it
never counts as a pass. If it fails only on API_NO_DATA, wait an hour and rerun the script once
before sending me the summary. In addition, every exception status must have a reason you can
explain.

## 8. Check the dashboard locally

```powershell
python -m http.server 8000
```

Open http://localhost:8000, check that every panel loads, then press Ctrl+C to stop.

## 9. Send for review (nothing is published yet)

Send me: the 00 output, the budget table, `freshness_and_gaps.csv`, `run_metadata.csv`,
`exceptions_summary.csv`, `validation_summary.md`. Publishing (a public GitHub repository and
Pages) happens only after that review and your approval.

## 10. 30-day run (only after the gate passes, and after 2027-01-02)

Window 2026-12-01 → 2027-01-01, `lookback_start` 2026-12-01. In `01`, `02` and `03` change
`< TIMESTAMP('2027-01-01')` to `< TIMESTAMP('2027-01-03')` so the settlement lookahead and the
block-gap check cover early January. This reads the December partitions again plus January:
follow step 3 (dry-run all three, check the January budget) before running anything.

## Revision 4: regenerate before publication (near 0 GB, about 20 minutes)

Do **not** rerun `01`–`04` or `07`, and do not start the 30-day run. Everything below reads only
your small `cctp_portfolio` tables.

1. Paste the new `sql/05_match_classify.sql` and **Run** (whole file).
2. In `sql/06_outputs.sql`, rerun these four queries one at a time and save each into
   `results/7d-2026-12-14_to_2026-12-21/`, replacing the old copy:
   `status_summary.csv`, `exceptions_summary.csv`, `exceptions.csv`, `validation_sample.csv`.
   Keep your revision 3 `run_metadata.csv` (its counts do not change). The package already
   contains the final `daily_summary.csv`, `settlement_stats.csv` and `fees.csv`.
3. Rerun the validator:
   `python scripts\validate_sample.py results\7d-2026-12-14_to_2026-12-21\validation_sample.csv`
   It writes `validation_results.csv` and **`validation_summary.md`**. Delete any old
   `validation_summary.csv` (it held Markdown).
4. Copy your revision 3 `exception_evidence_a.csv`, `_b.csv`, `_c.csv` and
   `freshness_and_gaps.csv` into the same folder.
5. Paste the validator summary table into `docs/VALIDATION.md` section 2, then follow
   `docs/PUBLISH.md`.

## Packaging (for me or a reviewer)

`sh scripts/package.sh` builds the ZIP from committed files with `git archive`, and fails if any
cache file is found.
