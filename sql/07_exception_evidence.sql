-- 07_exception_evidence.sql
-- Purpose: cross-check docs/EXCEPTION_REVIEW.md against our own extracted tables (7-day run).
-- Cost: reads only cctp_portfolio tables (a few MB). Run each query separately.

-- (a) Source burns of the 7 unmatched mints (source tx hashes from Circle's API, sourceTxHash).
-- Expected: 5 rows (burns 2026-12-03 to 2026-12-09, inside the extract but before lookback_start);
-- the Nov 27 and Oct 11 burns are before the extracted data, so they return no row.
SELECT burn_tx, burn_time, amount_raw / 1e6 AS amount_usdc
FROM cctp_portfolio.eth_burns
WHERE burn_tx IN (
  '0x1d3edddca3d5fedb11d6195ad34703597588f2fdb5fdee9c14d455ef6fade8d5',
  '0xf39c37732ba3ba4b7c0f4ee383704c44b0369be94ad5f37a6de913ac6dd7f755',
  '0x7267139aca6b436397a4b7266d38fcd85cfe3f6e4cf77ed8f599846189864b77',
  '0xad0c15325049cc9c6861ae349402e0d7850037c55f7066f8b5000cc0d3f82d01',
  '0xab194f185cca51b4c72607a429e8318f768a0196870bb3a42ba13ff440acc04e',
  '0x3705eb22f995fcd59d016ea67774770b72db93a901ff7386836d2836a9147a10',
  '0x77e525df6afd8afc5db9846f736b141ff9707a16913e4108b9512797a8921d5f')
ORDER BY burn_time;

-- (b) Any Arbitrum receive, at any time in the extract, carrying the nonces Circle assigned to
-- the 3 overdue burns. Expected: 0 rows (no destination settlement observed).
SELECT mint_tx, mint_time, nonce, cctp_version, source_domain
FROM cctp_portfolio.arb_receipts
WHERE nonce IN (
  '0x7c801976c60d305867e4b02b3415c6a95a3ca8484d237e39e71ea3f3d2f98a73',
  '0x52148406dbc384ef1469313397bdd6acc40afa05b4ae4afbf8ea803f9b454a61',
  '0xf0ba962d719051c6c036cc1ab78b47ce0dfa2cdf6a57f30878ac3488e4dfc170');

-- (c) Undecoded-message scope after the fix: senders of non-token messages in the window.
-- Expected from the 7-day review: 0xec0a380c... 139 and 0x7a576bb5... 15 on each chain.
SELECT record_type, status, reason, COUNT(*) AS records
FROM cctp_portfolio.transfers
WHERE record_type IN ('non_token_message', 'burn_undecoded', 'receive_undecoded')
GROUP BY record_type, status, reason
ORDER BY record_type, records DESC;
