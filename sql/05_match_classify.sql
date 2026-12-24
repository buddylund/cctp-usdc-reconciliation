-- 05_match_classify.sql
-- Purpose: pair Ethereum burns with Arbitrum mints and give every record one status.
-- Cost: reads only the small tables made by 01-04.
--
-- Why matching is by content, not nonce: in CCTP V2 Circle assigns the nonce off-chain, so the
-- burn on Ethereum carries an all-zero nonce. The only on-chain link is the message content
-- (the fingerprint in 04_decode.sql).
--
-- Search range on both chains: lookback_start to data_cutoff. Records after the common cutoff
-- are ignored on both chains. Only burns inside [window_start, window_end) are classified.
--
-- Match confidence, per fingerprint group (all burns and mints with the same content):
--   confirmed   one burn and one mint, mint at or after the burn
--   inferred    the same number of burns and mints (2 or more), every time-order pair has the
--               mint at or after its burn. Totals reconcile; which mint belongs to which burn
--               is inferred from time order. Shown separately from confirmed matches.
--   unresolved  any other group with a mint: unequal counts (for example an identical burn
--               before lookback_start), or a time-order pair with the mint before the burn.
--               These burns are NOT counted as matched.
--
-- Statuses (docs/METHODOLOGY.md has the full rules):
--   MATCHED            paired (confirmed or inferred); all checks pass; settled within threshold
--   DELAYED            as MATCHED, slower than the class threshold
--   PENDING            no mint, burn younger than expiry_hours at the data cutoff
--   OVERDUE_UNCLAIMED  no mint seen expiry_hours or more after the burn. Failure or attestation
--                      expiry is NOT verified from this data; funds are not shown to be lost
--   UNRESOLVED         content group cannot be paired one-to-one (see match confidence)
--   UNSUPPORTED        outside the method: V1 legacy redemptions, non-USDC tokens, messages from
--                      sender contracts other than TokenMessengerV2 (whatever their body format)
--   DATA_INCOMPLETE    cannot be judged: header unreadable, or TokenMessengerV2 body unreadable; no
--                      mint while Arbitrum blocks are missing between burn and cutoff; or a mint whose
--                      source burn is outside the searched range (record type says where)
--   MISMATCHED         paired, but amount, fee, recipient, token or burn-event checks disagree

CREATE OR REPLACE TABLE cctp_portfolio.transfers AS
WITH p AS (SELECT * FROM cctp_portfolio.params),
gap_days AS (
  SELECT chain, day FROM cctp_portfolio.chain_days WHERE missing_blocks > 0
),
usdc_burns AS (
  SELECT b.* FROM cctp_portfolio.eth_burns b, p
  WHERE b.source_domain = 0 AND b.destination_domain = 3
    AND b.sender = '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d'
    AND b.burn_token = '000000000000000000000000a0b86991c6218b36c1d19d4a2e9eb0ce3606eb48'
    AND b.decode_ok AND b.amount_fits
    AND b.burn_time >= p.lookback_start AND b.burn_time <= p.data_cutoff
),
v2_mints AS (
  SELECT r.* FROM cctp_portfolio.arb_receipts r, p
  WHERE r.cctp_version = 'v2' AND r.source_domain = 0
    AND r.sender = '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d'
    AND r.decode_ok
    AND r.mint_time >= p.lookback_start AND r.mint_time <= p.data_cutoff
),
b_ranked AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY fingerprint ORDER BY burn_time, burn_log_index) AS k
  FROM usdc_burns
),
m_ranked AS (
  SELECT *, ROW_NUMBER() OVER (PARTITION BY fingerprint ORDER BY mint_time, mint_log_index) AS k
  FROM v2_mints
),
fingerprint_groups AS (
  SELECT fingerprint,
         COALESCE(nb, 0) AS n_burns, COALESCE(nm, 0) AS n_mints
  FROM (SELECT fingerprint, COUNT(*) AS nb FROM b_ranked GROUP BY fingerprint) b
  FULL OUTER JOIN (SELECT fingerprint, COUNT(*) AS nm FROM m_ranked GROUP BY fingerprint) m
  USING (fingerprint)
),
order_ok AS (
  SELECT b.fingerprint, LOGICAL_AND(m.mint_time >= b.burn_time) AS all_in_order
  FROM b_ranked b JOIN m_ranked m ON m.fingerprint = b.fingerprint AND m.k = b.k
  GROUP BY b.fingerprint
),
group_conf AS (
  SELECT g.fingerprint, g.n_burns, g.n_mints,
    CASE WHEN g.n_mints = 0 THEN 'no_mint'
         WHEN g.n_burns = 0 THEN 'no_burn'
         WHEN g.n_burns = g.n_mints AND COALESCE(o.all_in_order, FALSE)
           THEN IF(g.n_burns = 1, 'confirmed', 'inferred')
         ELSE 'unresolved' END AS match_confidence
  FROM fingerprint_groups g LEFT JOIN order_ok o USING (fingerprint)
),
pairs AS (
  SELECT b.burn_tx, b.burn_log_index, m.mint_tx, m.mint_log_index
  FROM b_ranked b
  JOIN m_ranked m ON m.fingerprint = b.fingerprint AND m.k = b.k
  JOIN group_conf g ON g.fingerprint = b.fingerprint
  WHERE g.match_confidence IN ('confirmed', 'inferred')
),
burn_rows AS (
  SELECT
    'burn' AS record_type,
    b.burn_time, b.burn_tx, b.burn_log_index, m.mint_time, m.mint_tx, m.mint_log_index, m.nonce,
    b.amount_raw / 1e6 AS amount_usdc,
    b.max_fee_raw / 1e6 AS max_fee_usdc,
    m.fee_executed_raw / 1e6 AS fee_usdc,
    IF(b.min_finality_threshold <= 1000, 'fast', 'standard') AS transfer_class,
    b.hook_data_bytes > 0 AS has_hook,
    b.depositor = '71f54f818671cd0d7ea140da213e5c8b5c92a408' AS via_fees_contract,
    TIMESTAMP_DIFF(m.mint_time, b.burn_time, SECOND) / 60 AS settle_minutes,
    m.mint_time >= p.window_end AS settled_after_window,
    g.match_confidence,
    (m.maw_amount_net + m.maw_fee = b.amount_raw
       AND m.maw_fee = m.fee_executed_raw
       AND m.fee_executed_raw <= b.max_fee_raw
       AND CONCAT(REPEAT('0', 24), m.maw_recipient) = b.mint_recipient
       AND m.maw_token = 'af88d065e77c8cc2239327c5edb3a432268e5831'  -- public Arbitrum USDC contract address, not a secret  gitleaks:allow
       AND b.dfb_amount = b.amount_raw
       AND b.relay_fields_empty) AS checks_pass,
    TIMESTAMP_DIFF(p.data_cutoff, b.burn_time, MINUTE) / 60 AS age_hours_at_cutoff,
    EXISTS (SELECT 1 FROM gap_days d
            WHERE d.chain = 'arbitrum' AND d.day BETWEEN DATE(b.burn_time) AND DATE(p.data_cutoff)) AS arb_gap_after_burn,
    p.window_end AS w_end, p.expiry_hours AS w_expiry,
    p.fast_delay_minutes AS w_fast, p.standard_delay_minutes AS w_standard
  FROM b_ranked b
  CROSS JOIN p
  JOIN group_conf g ON g.fingerprint = b.fingerprint
  LEFT JOIN pairs x ON x.burn_tx = b.burn_tx AND x.burn_log_index = b.burn_log_index
  LEFT JOIN m_ranked m ON m.mint_tx = x.mint_tx AND m.mint_log_index = x.mint_log_index
  WHERE b.burn_time >= p.window_start AND b.burn_time < p.window_end
),
classified_burns AS (
  SELECT *,
    CASE
      WHEN match_confidence = 'unresolved' THEN 'UNRESOLVED'
      WHEN mint_tx IS NOT NULL AND NOT COALESCE(checks_pass, FALSE) THEN 'MISMATCHED'
      WHEN mint_tx IS NOT NULL AND settle_minutes > IF(transfer_class = 'fast', w_fast, w_standard) THEN 'DELAYED'
      WHEN mint_tx IS NOT NULL THEN 'MATCHED'
      WHEN arb_gap_after_burn THEN 'DATA_INCOMPLETE'
      WHEN age_hours_at_cutoff < w_expiry THEN 'PENDING'
      ELSE 'OVERDUE_UNCLAIMED'
    END AS status
  FROM burn_rows
),
other_burns AS (
  -- Order matters: a message from another sender contract is outside scope (UNSUPPORTED) even
  -- though its body is not a burn message; only a header that cannot be read, or a
  -- TokenMessengerV2 message whose burn body cannot be read, is a genuine decoding failure.
  SELECT
    CASE WHEN LENGTH(b.sender) < 64 THEN 'burn_undecoded'
         WHEN b.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d' THEN 'non_token_message'
         WHEN NOT (b.decode_ok AND b.amount_fits) THEN 'burn_undecoded'
         ELSE 'burn_unsupported' END AS record_type,
    b.burn_time, b.burn_tx, b.burn_log_index,
    IF(b.sender = '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d' AND b.decode_ok AND b.amount_fits,
       b.amount_raw / 1e6, NULL) AS amount_usdc,
    CASE WHEN LENGTH(b.sender) < 64 THEN 'DATA_INCOMPLETE'
         WHEN b.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d' THEN 'UNSUPPORTED'
         WHEN NOT (b.decode_ok AND b.amount_fits) THEN 'DATA_INCOMPLETE'
         ELSE 'UNSUPPORTED' END AS status,
    CASE WHEN LENGTH(b.sender) < 64 THEN 'message header shorter than the V2 format'
         WHEN b.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d'
           THEN CONCAT('message sender 0x', SUBSTR(b.sender, 25), ' is not TokenMessengerV2')
         WHEN NOT b.decode_ok THEN 'TokenMessengerV2 message shorter than the V2 burn format'
         WHEN NOT b.amount_fits THEN 'amount too large to decode as INT64'
         ELSE 'burn token is not USDC' END AS reason
  FROM cctp_portfolio.eth_burns b, p
  WHERE b.destination_domain = 3 AND b.source_domain = 0
    AND b.burn_time >= p.window_start AND b.burn_time < p.window_end
    AND NOT (b.decode_ok AND b.amount_fits
             AND b.sender = '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d'
             AND b.burn_token = '000000000000000000000000a0b86991c6218b36c1d19d4a2e9eb0ce3606eb48')
),
-- Mints in the window that are not in a confirmed or inferred pair. For mints with no burn in
-- the searched range, look for the latest burn with the same content earlier in the extracted
-- Ethereum data (from 2026-12-01). This is an UNVERIFIED CANDIDATE only: identical content can
-- repeat, and in the 7-day run the candidate for one 0.50 USDC mint was not the source Circle
-- reports. It is kept in candidate_source_tx, never in burn_tx. Exception rows are verified by
-- the destination nonce in scripts/validate_sample.py.
older_source AS (
  SELECT m.mint_tx, m.mint_log_index, e.burn_time, e.burn_tx
  FROM m_ranked m
  CROSS JOIN p
  JOIN cctp_portfolio.eth_burns e
    ON e.fingerprint = m.fingerprint AND e.burn_time < p.lookback_start AND e.burn_time <= m.mint_time
  QUALIFY ROW_NUMBER() OVER (PARTITION BY m.mint_tx, m.mint_log_index ORDER BY e.burn_time DESC) = 1
),
unpaired_mints AS (
  SELECT CASE WHEN g.match_confidence = 'unresolved' THEN 'mint_unresolved'
              WHEN o.burn_tx IS NOT NULL THEN 'mint_candidate_before_lookback'
              ELSE 'mint_no_candidate_in_extract' END AS record_type,
         o.burn_time AS candidate_source_time, o.burn_tx AS candidate_source_tx,
         m.mint_time, m.mint_tx, m.mint_log_index, m.nonce,
         m.amount_raw / 1e6 AS amount_usdc, m.fee_executed_raw / 1e6 AS fee_usdc,
         IF(g.match_confidence = 'unresolved', 'UNRESOLVED', 'DATA_INCOMPLETE') AS status,
         CASE WHEN g.match_confidence = 'unresolved'
                THEN 'identical transfers cannot be paired one-to-one in the searched range'
              WHEN o.burn_tx IS NOT NULL
                THEN 'no burn in the searched range; an earlier burn with the same content exists before lookback_start (unverified candidate, see candidate_source_tx)'
              ELSE 'no burn in the searched range, and none with the same content in the extracted Ethereum data (from 2026-12-01)' END AS reason,
         g.match_confidence
  FROM m_ranked m
  CROSS JOIN p
  JOIN group_conf g ON g.fingerprint = m.fingerprint
  LEFT JOIN pairs x ON x.mint_tx = m.mint_tx AND x.mint_log_index = m.mint_log_index
  LEFT JOIN older_source o ON o.mint_tx = m.mint_tx AND o.mint_log_index = m.mint_log_index
  WHERE x.mint_tx IS NULL AND m.mint_time >= p.window_start AND m.mint_time < p.window_end
),
prewindow_mints AS (
  SELECT 'mint_prewindow_burn' AS record_type, m.mint_time, m.mint_tx, m.mint_log_index, m.nonce,
         b.burn_time, b.burn_tx, m.amount_raw / 1e6 AS amount_usdc,
         'MATCHED' AS status, 'burn before window_start; counted on the burn side of its own window' AS reason,
         g.match_confidence
  FROM pairs x
  JOIN m_ranked m ON m.mint_tx = x.mint_tx AND m.mint_log_index = x.mint_log_index
  JOIN b_ranked b ON b.burn_tx = x.burn_tx AND b.burn_log_index = x.burn_log_index
  JOIN group_conf g ON g.fingerprint = b.fingerprint
  CROSS JOIN p
  WHERE b.burn_time < p.window_start AND m.mint_time >= p.window_start AND m.mint_time < p.window_end
),
other_receives AS (
  SELECT
    CASE WHEN r.cctp_version = 'v1_legacy' THEN 'legacy_v1_receive'
         WHEN LENGTH(r.sender) < 64 OR r.source_domain IS NULL THEN 'receive_undecoded'
         WHEN r.source_domain != 0 THEN 'other_source_domain'
         WHEN r.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d' THEN 'non_token_message'
         ELSE 'receive_undecoded' END AS record_type,
    r.mint_time, r.mint_tx, r.mint_log_index, r.nonce,
    CASE WHEN r.cctp_version = 'v1_legacy' THEN 'UNSUPPORTED'
         WHEN LENGTH(r.sender) < 64 OR r.source_domain IS NULL THEN 'DATA_INCOMPLETE'
         WHEN r.source_domain != 0 THEN 'UNSUPPORTED'
         WHEN r.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d' THEN 'UNSUPPORTED'
         ELSE 'DATA_INCOMPLETE' END AS status,
    CASE WHEN r.cctp_version = 'v1_legacy' THEN 'CCTP V1 legacy redemption (V1 burns disabled since 2026-12-01)'
         WHEN LENGTH(r.sender) < 64 OR r.source_domain IS NULL THEN 'MessageReceived data shorter than the V2 format'
         WHEN r.source_domain != 0 THEN 'source chain is not Ethereum (out of scope)'
         WHEN r.sender != '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d'
           THEN CONCAT('message sender 0x', SUBSTR(r.sender, 25), ' is not TokenMessengerV2')
         ELSE 'TokenMessengerV2 message body shorter than the V2 burn format' END AS reason
  FROM cctp_portfolio.arb_receipts r, p
  WHERE r.mint_time >= p.window_start AND r.mint_time < p.window_end
    AND NOT (r.cctp_version = 'v2' AND r.source_domain = 0 AND r.decode_ok
             AND r.sender = '00000000000000000000000028b5a0e9c621a5badaa536219b3a228c8168cf5d')
)
SELECT record_type, status,
  CASE status
    WHEN 'UNRESOLVED' THEN 'identical transfers cannot be paired one-to-one in the searched range'
    WHEN 'MISMATCHED' THEN 'paired by content but amount, fee, recipient, token or burn-event checks disagree'
    WHEN 'DELAYED' THEN 'settled, slower than the class threshold'
    WHEN 'PENDING' THEN 'no mint yet; burn younger than the expiry window at the data cutoff'
    WHEN 'DATA_INCOMPLETE' THEN 'no mint seen, and Arbitrum blocks are missing between the burn and the cutoff'
    WHEN 'OVERDUE_UNCLAIMED' THEN 'no mint seen 24 h or more after the burn; not verified as failed or expired; funds not shown lost'
    ELSE IF(settled_after_window, 'settled after window_end', NULL) END AS reason,
  match_confidence,
  burn_time, burn_tx, burn_log_index, mint_time, mint_tx, mint_log_index, nonce,
  amount_usdc, max_fee_usdc, fee_usdc, transfer_class, has_hook, via_fees_contract,
  settle_minutes, settled_after_window, checks_pass, age_hours_at_cutoff,
  CAST(NULL AS STRING) AS candidate_source_tx, CAST(NULL AS TIMESTAMP) AS candidate_source_time
FROM classified_burns
UNION ALL
SELECT record_type, status, reason, NULL, burn_time, burn_tx, burn_log_index, NULL, NULL, NULL, NULL,
  amount_usdc, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM other_burns
UNION ALL
SELECT record_type, status, reason, match_confidence, NULL, NULL, NULL, mint_time, mint_tx, mint_log_index, nonce,
  amount_usdc, NULL, fee_usdc, NULL, NULL, NULL, NULL, NULL, NULL, NULL, candidate_source_tx, candidate_source_time
FROM unpaired_mints
UNION ALL
SELECT record_type, status, reason, match_confidence, burn_time, burn_tx, NULL, mint_time, mint_tx, mint_log_index, nonce,
  amount_usdc, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM prewindow_mints
UNION ALL
SELECT record_type, status, reason, NULL, NULL, NULL, NULL, mint_time, mint_tx, mint_log_index, nonce,
  NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL
FROM other_receives;
