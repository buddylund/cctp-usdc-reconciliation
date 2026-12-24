# Known limitations

This is a portfolio project, not a production reconciliation service or monitoring product.

- **Content matching, not nonce matching.** V2 nonces are assigned off-chain, so pairs come from
  message content. Identical transfers are either inferred (equal counts, time order) and reported
  separately, or left unresolved and not counted as matched. Only the Circle API sample checks
  which mint belongs to which burn.
- **Sample validation.** Circle's API is used on a sample, not on every transfer.
- **Failure and expiry are not verified.** A reverted `receiveMessage` emits no logs, and the
  attestation's expiry is not on-chain until a mint is attempted. OVERDUE_UNCLAIMED means only
  "no successful mint seen 24 hours or more after the burn".
- **Fixed thresholds.** The 24 h expiry and the 15/120-minute delay thresholds are
  assumptions, not Circle service levels.
- **Upfront fees not counted.** Fees paid through TokenMessengerWithFees are outside the
  message; only `feeExecuted` is reported. Burns through that contract are counted.
- **Hooks not verified.** Hook data is part of the match key, but hook execution on Arbitrum is
  not checked.
- **One corridor, one token.** Ethereum to Arbitrum, USDC, CCTP V2. Other chains, the reverse
  direction and V1 transfers are out of scope.
- **Third-party data.** Results depend on Google's public datasets (Arbitrum is marked Preview)
  and their freshness. Days with missing blocks are reported by `01_freshness_and_gaps.sql`.
- **Data cutoff and gaps.** The common cutoff is the earlier chain's last block. Missing blocks are
  detected per day; an unsettled burn is marked DATA_INCOMPLETE if Arbitrum blocks are missing
  between it and the cutoff. Gaps are found by block-number continuity only, not by checking
  that every log in a present block was loaded.
- **Searched range.** Burns are searched from `lookback_start` (two days before the window).
  Late redemptions of older burns show as `mint_candidate_before_lookback` or
  `mint_no_candidate_in_extract` (DATA_INCOMPLETE), not as matches. The 7-day run had 7, all
  confirmed settled by Circle's API (`docs/EXCEPTION_REVIEW.md`).
- **Candidate sources are unverified.** An earlier burn with the same content is only a candidate:
  in the 7-day run one candidate was not the source Circle reports. Exceptions are verified by
  destination nonce instead.
- **No manual spot checks.** The 7-day results were checked against Circle's API (automated) and
  reviewed with AI assistance; no manual Etherscan/Arbiscan checks were performed.
- **Capped export.** `exceptions.csv` holds at most 2,000 rows; totals are in
  `exceptions_summary.csv` and `run_metadata.csv`.
- **Point in time.** Results describe the stated window and cutoff only. Sandbox tables expire
  after 60 days; the exported CSVs in `results/` are the record.
