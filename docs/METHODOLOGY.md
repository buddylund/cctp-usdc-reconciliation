# Methodology

## Question

For USDC moved from Ethereum to Arbitrum through Circle's CCTP V2 in a fixed window, which
burns on Ethereum were minted on Arbitrum, how long did that take, what fee was charged, and
what did not settle and why?

## Scope

- Burns on Ethereum (domain 0) sent to Arbitrum (domain 3) by TokenMessengerV2, burn token USDC.
- First run: 7 days of burns (2026-12-14 to 2026-12-21 UTC). A 30-day run (December 2026) only
  after the 7-day method passes validation.
- December 2026 is V2-only on the burn side: Circle disabled V1 burns on 2026-12-01. V1
  redemptions still seen on Arbitrum are counted as UNSUPPORTED context.

## Data and cutoff

Public Google BigQuery tables of Ethereum and Arbitrum logs. Only the CCTP contracts' logs are
copied into a private dataset (`02`, `03`); everything else runs on those copies. Facts about
contracts, events and layouts, with sources: `docs/CCTP_FACTS.md`.

`01` records each chain's blocks per day, and counts block numbers missing inside a day or between
consecutive days. The **common data cutoff** is the earlier of the two chains' last block. Records
after it are ignored on both chains, so neither chain is judged on data the other does not have.
The run stops if the window ends after the cutoff.

## Matching

CCTP V2 nonces are assigned off-chain, so the burn transaction carries no usable nonce. The link
between the two chains is the message itself. On Ethereum the full message is in `MessageSent`; on
Arbitrum the body is in `MessageReceived`. The fields that exist on both sides and never change
(source domain, sender, body version, burn token, mint recipient, amount, message sender, max fee,
hook data) are hashed into a fingerprint. The four fields the attestation service fills in later
(nonce, finality executed, fee executed, expiration block) are excluded.

Burns and mints are searched from `lookback_start` to the cutoff and grouped by fingerprint. Each
group gets a match confidence:

| Confidence | Rule | Counted as matched? |
|---|---|---|
| confirmed | one burn and one mint, the mint at or after the burn | yes |
| inferred | equal numbers of burns and mints (2 or more), and in time order every mint is at or after its burn. The totals reconcile; which mint belongs to which burn is inferred. | yes, but always reported separately |
| unresolved | any other group with a mint: unequal counts (for example an identical burn before `lookback_start` whose mint falls in range), or a time-order pair with the mint before the burn | no |

Each confirmed or inferred pair must also pass integrity checks: `MintAndWithdraw` net amount + fee =
burned amount; `feeCollected` = `feeExecuted` ≤ `maxFee`; the mint recipient and the Arbitrum USDC
token agree; the Ethereum `DepositForBurn` amount equals the message amount; and the source relay
fields are empty, as the contract code says they must be.

## Statuses

| Status | Rule |
|---|---|
| MATCHED | Confirmed or inferred pair, all checks pass, settled within the class threshold |
| DELAYED | As MATCHED, slower than 15 min (Fast) or 120 min (Standard) |
| PENDING | No mint, and the burn is younger than 24 h at the cutoff (it can still settle normally) |
| OVERDUE_UNCLAIMED | No mint seen 24 h or more after the burn. Failure and attestation expiry are not verified from this data, and funds are not shown to be lost (see `docs/EXCEPTION_REVIEW.md`) |
| UNRESOLVED | The burn's content group is unresolved (see above) |
| UNSUPPORTED | Outside the method: non-USDC burns, V1 legacy redemptions, other source chains, and valid messages from sender contracts other than TokenMessengerV2 (`non_token_message`, whatever their body format; the sender is named in the reason) |
| DATA_INCOMPLETE | Cannot be judged from this data: a message header that cannot be read, or a TokenMessengerV2 message whose burn body cannot be read; a burn with no mint while Arbitrum blocks are missing between the burn and the cutoff; a mint in the window whose source burn is outside the searched range: `mint_candidate_before_lookback` (an earlier burn with the same content exists; reported only as an unverified `candidate_source_tx`, because identical content can repeat) or `mint_no_candidate_in_extract` |
| MISMATCHED | Paired, but an integrity check fails |

Window edges: burns are judged on the burn side. A burn inside the window that settles after the
window end is still MATCHED and flagged `settled_after_window`. A mint inside the window whose burn
came before the window start is shown as `mint_prewindow_burn` and is not counted again.

Thresholds (expiry 24 h, delay 15/120 min) are stated assumptions, set in one place (`params` in
`sql/04_decode.sql`), and printed on the dashboard.

## Exceptions and exports

An exception is any record that is not a confirmed match settled inside the window. The full counts
by status are in `exceptions_summary.csv`. The row export `exceptions.csv` is capped at 2,000 rows;
`run_metadata.csv` records the total, exported and truncated counts, and the dashboard shows them.

## Validation

1. Local tests (`tests/`) run the same SQL in DuckDB on synthetic logs encoded from Circle's contract
   layouts. They cover every status, window edges, identical transfers (equal and unequal counts),
   an identical transfer crossing the lookback boundary, out-of-order settlement, missing blocks,
   the common cutoff, the window guard, and exception truncation.
2. A repeatable sample (30 confirmed, up to 20 inferred, up to 20 unresolved, up to 20 per other
   exception status) is checked against Circle's API: for each sampled burn, the nonce Circle
   assigned must equal the nonce of the paired mint, and the fee must agree.
3. Exception rows are looked up in Circle's API: burns by transaction hash, mint-side rows by their
   destination nonce, never by a content-based candidate. Manual spot checks on Etherscan and
   Arbiscan were planned but were not performed for the 7-day run.

Gate for the 30-day run: at least one confirmed match sampled; every sampled confirmed and inferred
match agrees with Circle; missing API data counts as a failure; and every exception status has an
explained reason (`docs/EXCEPTION_REVIEW.md`). Results: `docs/VALIDATION.md`.

The validation is automated, plus an AI-assisted review of the exceptions. No manual spot checks
were performed, and it is not an independent human audit.
