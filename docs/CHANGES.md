# Changes from the pre-execution review (revision 2)

Scope: only the eight review findings. No new features, infrastructure or spending.

| # | Finding | Fix | Regression tests (`tests/`) |
|---|---|---|---|
| 1 | Freshness and missing blocks not used in classification | `01` now writes `cctp_portfolio.chain_days`, with missing block numbers inside each day and across day boundaries. `04` sets a common data cutoff (the earlier chain's last block) and stops if the window ends after it. `05` ignores records after the cutoff on both chains, and marks an unsettled burn DATA_INCOMPLETE when Arbitrum blocks are missing between the burn and the cutoff. | `test_common_cutoff_is_earlier_chain`, `test_mint_after_common_cutoff_is_ignored`, `test_missing_arbitrum_blocks_make_unmatched_burns_data_incomplete`, `test_window_past_cutoff_stops_the_run` |
| 2 | Ambiguous time-order pairings counted as matches | Each content group is confirmed (1 burn, 1 mint), inferred (equal counts of 2 or more, all in time order) or unresolved (anything else). Unresolved burns and mints get status UNRESOLVED and are not matched. Daily, settlement, fee and status outputs and the dashboard show confirmed and inferred separately. | `test_equal_duplicates_are_inferred_not_confirmed`, `test_unequal_duplicates_are_unresolved`, `test_dashboard_stats_separate_confirmed_inferred_unresolved` |
| 3 | Validation gate too weak | `evaluate_gate()`: needs at least one confirmed row; every confirmed and inferred row must be AGREE. API_NO_DATA, DISAGREE or SKIPPED fails the gate. Two candidate messages in one transaction give API_NO_DATA, not a guess. SQL tests cover duplicates, out-of-order settlement and an identical transfer crossing the lookback boundary. | `test_gate_*` (4), `test_duplicate_transfers_in_one_tx_are_not_guessed`, `test_identical_transfer_crossing_lookback_is_unresolved`, `test_out_of_order_settlement_of_different_transfers` |
| 4 | No cumulative query budget | Runbook step 3: dry-run all three extractions before running any. Run only if the total is ≤ 700 GB and each is ≤ 400 GB, keeping 300 GB of the 1,000 GB monthly allowance for corrections. `RUN_LOG.md` has a running-total budget table. | Procedure (runbook), not code |
| 5 | Capped export described as complete | New `exceptions_summary.csv` (full counts). `run_metadata.csv` adds `exceptions_total`, `exceptions_exported` and `exceptions_truncated`. The dashboard prints total, exported and shown counts. | `test_exception_counts_reported_and_truncation_flagged` |
| 6 | "Failed" claimed without verification | FAILED_OR_UNCLAIMED is renamed OVERDUE_UNCLAIMED: "no mint seen 24 h or more after the burn; failure or expiry not verified". | `test_no_mint_after_expiry_is_overdue_unclaimed` |
| 7 | Python cache files in the package | `scripts/package.sh` builds the ZIP with `git archive` (committed files only) and fails if any cache file is present. | `test_gitignore_excludes_caches`, `test_package_script_uses_git_archive`, `test_no_cache_files_tracked` |
| 8 | Regression tests | 36 tests in total (21 before). | `pytest -q tests` |

# Changes after the 7-day real-data run (revision 3)

Scope: the review findings on the 7-day evidence only. No re-extraction, no new features.

| Finding | Fix | Regression tests |
|---|---|---|
| 154 undecoded messages on each chain came from two non-TokenMessengerV2 senders (`0xec0a380c…` 139, `0x7a576bb5…` 15) | `05` checks the sender before the burn body: a readable message from any other sender is UNSUPPORTED (`non_token_message`, sender named in the reason). An unreadable header, or a TokenMessengerV2 message with an unreadable burn body, stays DATA_INCOMPLETE. | `test_other_sender_messages_are_unsupported_on_both_chains`, `test_genuine_decoding_failures_stay_data_incomplete` |
| 7 unmatched mints and 3 overdue burns needed Circle API evidence | Investigation in `docs/EXCEPTION_REVIEW.md` and `results/…/exception_review.csv`, cross-checked by `sql/07_exception_evidence.sql`. `05` now looks for an unmatched mint's source burn earlier in the extracted data: `mint_source_before_lookback` (burn named) or `mint_source_not_extracted`. The overdue reason no longer suggests loss or expiry. | `test_mint_with_source_before_lookback_names_the_burn`; `test_other_records` updated |
| BigQuery reserved word `GROUPS` (fixed by the founder in the console) | CTE renamed `fingerprint_groups` in the repository. | `test_no_reserved_word_groups_as_cte_name` |
| Validator could pass with a missing fee or amount | Confirmed and inferred rows need nonce, amount and fee present on both sides and equal; otherwise MISSING_FIELDS or DISAGREE, and the gate fails. | `test_missing_api_amount_fails`, `test_missing_api_fee_fails`, `test_missing_sample_fee_fails`, `test_amount_mismatch_disagrees` |

Tests: 44 (36 before).

# Changes after the final evidence review (revision 4)

Scope: the review findings only. The main matching method is unchanged; nothing new is added.

| Finding | Fix | Regression tests |
|---|---|---|
| For the 0.50 USDC late redemption (mint `0x48a1442d…`), content matching picked burn `0xb797c374…`; Circle names `0x7267139a…` as the source | An earlier content match is an unverified candidate: kept in `candidate_source_tx`, never in `burn_tx`. Record types renamed `mint_candidate_before_lookback` and `mint_no_candidate_in_extract`. | `test_older_content_match_is_a_candidate_not_the_source`, `test_repeated_content_candidate_is_never_presented_as_source` (reproduces the case) |
| The exception validator queried Circle by the guessed source and got API_NO_DATA | Mint-side rows are looked up by destination nonce. The validator records Circle's `sourceTxHash` and `destinationMintTxHash` and notes whether the candidate matches. | `test_mint_exception_queried_by_nonce_and_candidate_compared`, `test_burn_rows_still_queried_by_transaction` |
| The dashboard mixed actionable exceptions with 29,978 unsupported records | Three groups: actionable in scope, settled but flagged, outside scope (counts only). `exceptions.csv` now sorts UNSUPPORTED last, so the cap only cuts out-of-scope rows, and the dashboard warns otherwise. | `test_in_scope_exceptions_exported_before_unsupported` |
| `validation_summary.csv` held Markdown | The validator writes `validation_summary.md`; the publication check rejects a `validation_summary.csv`. | `test_no_markdown_saved_as_csv_in_results` |
| Original evidence | Kept unchanged in `results/7d-2026-12-14_to_2026-12-21/original-evidence/`. | — |

Tests: 49 (44 before).
