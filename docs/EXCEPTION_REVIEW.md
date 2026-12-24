# Exception review: 7-day run (burns 2026-12-14 to 2026-12-21 UTC)

Checked 2026-12-24 by AI-assisted lookups of Circle's public API (`GET /v2/messages/0`, by nonce
for mints and by transaction hash for burns) and Etherscan transaction pages. This was not a manual
or independent human check. Row-level evidence:
[`results/7d-2026-12-14_to_2026-12-21/exception_review.csv`](../results/7d-2026-12-14_to_2026-12-21/exception_review.csv).
Cross-check against our own tables: `sql/07_exception_evidence.sql`.

This review separates three questions that the on-chain data alone cannot answer together:

1. **Source coverage:** is the source burn inside the data we searched?
2. **Attestation:** has Circle attested the message (`status = complete`)?
3. **Destination settlement:** has the USDC actually been minted on Arbitrum?

## Seven unmatched mints: settled; source burns outside the searched range

| Arbitrum mint (UTC) | USDC | Source burn (UTC) | Days later | Source coverage |
|---|---|---|---|---|
| 2026-12-14 02:25 | 11,335.42 | 2026-12-04 23:10 | 9.1 | before lookback, inside extract |
| 2026-12-14 03:19 | 5.90 | 2026-11-27 09:16 | 16.8 | before extract |
| 2026-12-14 06:36 | 0.50 | 2026-12-04 06:39 | 10.0 | before lookback, inside extract |
| 2026-12-17 14:22 | 1,888,641.21 | 2026-12-03 14:08 | 14.0 | before lookback, inside extract |
| 2026-12-17 16:22 | 35,000.00 | 2026-12-04 16:29 | 13.0 | before lookback, inside extract |
| 2026-12-17 19:04 | 33.60 | 2026-10-11 17:39 | 67.1 | before extract |
| 2026-12-20 10:10 | 109.75 | 2026-12-09 00:56 | 11.4 | before lookback, inside extract |

For all seven, Circle reports the attestation as `complete`. Its `destinationMintTxHash` is the
same Arbitrum transaction we observed, and the API's source transaction is a `depositForBurn`
call to TokenMessengerV2 on Ethereum. Every source burn predates `lookback_start`
(2026-12-12): five fall inside our extracted Ethereum data (which starts 2026-12-01), and two
predate it.

**Conclusion:** these transfers settled. They are late redemptions of older burns, so they are
source-coverage gaps, not mismatches. Their status stays DATA_INCOMPLETE, because the burn sits
outside the range the method searches.

## Real-data finding: a content-based source is only a candidate

Revision 3 looked for each unmatched mint's source by message content earlier in the extracted
data. For the 0.50 USDC late redemption (mint `0x48a1442d…`), it selected burn `0xb797c374…`.
Circle's API names `0x7267139a…` (2026-12-04 06:39 UTC) as the actual source. The same sender had
sent identical 0.50 USDC transfers more than once, and content matching picked the latest. The
validator then queried Circle by that wrong burn, which produced the API_NO_DATA result for the
exception row.

Revision 4, with no change to the main matching method:

- An earlier content match is reported only as `candidate_source_tx` (an unverified candidate),
  never in the `burn_tx` column. Record types: `mint_candidate_before_lookback` (a candidate
  exists) and `mint_no_candidate_in_extract` (none).
- The validator checks mint-side exception rows by their destination nonce, which is exact. It
  records Circle's `sourceTxHash` and `destinationMintTxHash`, and notes whether the candidate
  matches Circle's source.
- The original evidence, including the API_NO_DATA result, is kept in
  `results/7d-2026-12-14_to_2026-12-21/original-evidence/`.

## Three overdue burns: attested, not yet redeemed, not shown lost

| Ethereum burn (UTC) | USDC | Class | Circle status | Destination mint |
|---|---|---|---|---|
| 2026-12-14 00:04 | 168.42 | Standard | complete | none returned; none seen on Arbitrum to the cutoff |
| 2026-12-15 12:46 | 1,029.22 | Standard | complete | none returned; none seen on Arbitrum to the cutoff |
| 2026-12-20 18:27 | 5.61 | Fast requested, attested at finalized | complete | none returned; none seen on Arbitrum to the cutoff |

All three messages have `destinationCaller` set to zero, so anyone may submit them on Arbitrum.
They also have `expirationBlock` set to 0. Circle's TokenMessengerV2 accepts a message when
`expirationBlock == 0 || expirationBlock > block.number`, so these attestations do not expire.

**Conclusion:** Circle has attested all three, and no destination settlement is observed. The
mint can still be submitted, so nothing here shows funds are lost or that a transfer failed.
They stay OVERDUE_UNCLAIMED.

## What this review does not establish

- It does not show why the recipients have not redeemed the three overdue burns.
- The API was read once, on 2026-12-24. A later mint would change the overdue status.
- Etherscan and Circle's API are third-party sources. The cross-check queries in
  `sql/07_exception_evidence.sql` confirm the parts our own data can confirm.
