# USDC bridge reconciliation: Ethereum → Arbitrum (Circle CCTP V2)

A portfolio project that reconciles USDC burned on Ethereum with USDC minted on Arbitrum
through Circle's Cross-Chain Transfer Protocol (CCTP V2). It attempts to pair each in-scope burn with its mint,
measures settlement time and fees, and gives every transfer that did not settle cleanly a
status and a reason: pending, delayed, overdue or unclaimed, unresolved, unsupported,
data-incomplete or mismatched.

**Planned dashboard URL (after publication):** `https://buddylund.github.io/cctp-usdc-reconciliation/` (static page
built from the CSV files in `results/`).

> Portfolio project, not a production service. Built entirely from free public data (Google
> BigQuery sandbox, no billing account). Matching is checked on a sample against Circle's
> public API; it is not an independent human audit.

## Results: 7-day run

Burns from 2026-12-14 to 2026-12-21 UTC; data cutoff 2026-12-24 16:41 UTC; no missing blocks on
either chain.

| | |
|---|---|
| USDC burns, Ethereum → Arbitrum | 1,363 (about $96.5 million) |
| Settled, confirmed one-to-one | 1,287 (1,268 on time, 19 delayed) |
| Settled, inferred (identical transfers) | 73 |
| Unresolved | 0 |
| Overdue or unclaimed | 3 ($1,203): attested by Circle, not yet redeemed, no expiry |
| Median settlement | Fast 0.38 min · Standard 17.5 min (confirmed matches) |
| Circle API check | 50 of 50 sampled pairs agree on nonce, amount and fee |
| Exceptions | 10 in-scope review records (7 late redemptions, 3 overdue) · 98 settled but flagged · 29,978 outside scope |

Seven mints in the window came from burns made before the searched range (late redemptions, all
confirmed settled by Circle). One real-data lesson: a source found by matching content alone is
only a candidate. For one of these mints it was not the burn Circle reports, so exceptions are
verified by destination nonce. Details: [docs/EXCEPTION_REVIEW.md](docs/EXCEPTION_REVIEW.md).

Validation is automated (the Circle API cross-check) plus an AI-assisted review of the exceptions.
No manual spot checks or independent human audit were performed.

## Why this is not trivial

In CCTP V2 Circle assigns the message nonce off-chain, so the burn transaction on Ethereum has
no nonce to join on. This project matches on the message content instead. Identical transfers are
reported as inferred or unresolved, never as confirmed matches, and a sample of pairs is checked
against the nonces Circle reports.
Details: [docs/METHODOLOGY.md](docs/METHODOLOGY.md).

## Contents

| Path | What |
|---|---|
| `sql/00`–`03` | Schema check, freshness and gap check, extraction of CCTP logs (BigQuery GoogleSQL) |
| `sql/04_decode.sql` | Parameters and byte-level decoding of CCTP V2 messages |
| `sql/05_match_classify.sql` | Burn-to-mint matching and status rules |
| `sql/06_outputs.sql` | The eight result tables exported to `results/` |
| `sql/07_exception_evidence.sql` | Cross-checks the exception review against the extracted tables |
| `scripts/validate_sample.py` | Cross-checks a sample against Circle's API (standard library only) |
| `scripts/package.sh` | Builds the ZIP from committed files only |
| `tests/` | Runs the SQL in DuckDB on synthetic logs encoded from Circle's contract layouts |
| `index.html` | Static dashboard (GitHub Pages) |
| `docs/` | [Methodology](docs/METHODOLOGY.md), [CCTP facts and sources](docs/CCTP_FACTS.md), [limitations](docs/LIMITATIONS.md), [validation](docs/VALIDATION.md), [runbook](docs/RUNBOOK.md), [run log](docs/RUN_LOG.md), [review changes](docs/CHANGES.md), [exception review](docs/EXCEPTION_REVIEW.md), [publication checklist](docs/PUBLISH.md) |

## Reproduce

Follow [docs/RUNBOOK.md](docs/RUNBOOK.md). Local tests:

```
pip install -r requirements-dev.txt
pytest -q tests
```

## License

MIT
