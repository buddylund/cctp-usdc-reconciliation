-- 04_decode.sql
-- Purpose: set the observation window, then decode the raw CCTP V2 logs into one row per
-- burn (Ethereum) and one row per receive (Arbitrum).
-- Cost: reads only the two small tables made by 02 and 03.
--
-- Byte layouts come from circlefin/evm-cctp-contracts src/messages/v2/MessageV2.sol and
-- BurnMessageV2.sol (also Circle's CCTP technical guide). Hex character positions below are
-- 1-based: byte offset b starts at character 2*b + 1.
--
--   Message header             bytes   hex chars
--     version                  0..4    1..8
--     sourceDomain             4..8    9..16
--     destinationDomain        8..12   17..24
--     nonce                    12..44  25..88    (zero on the source chain: assigned off-chain)
--     sender                   44..76  89..152
--     recipient                76..108 153..216
--     destinationCaller        108..140 217..280
--     minFinalityThreshold     140..144 281..288
--     finalityThresholdExecuted 144..148 289..296 (zero on the source chain)
--     messageBody              148..   297..
--   Burn message body (offsets relative to the body)
--     version                  0..4    1..8
--     burnToken                4..36   9..72
--     mintRecipient            36..68  73..136
--     amount                   68..100 137..200
--     messageSender            100..132 201..264
--     maxFee                   132..164 265..328
--     feeExecuted              164..196 329..392  (zero on the source chain)
--     expirationBlock          196..228 393..456  (zero on the source chain)
--     hookData                 228..   457..
--
-- Matching key ("fingerprint"): SHA-256 of every field that is identical on both chains:
-- sourceDomain, sender, body version, burnToken, mintRecipient, amount, messageSender,
-- maxFee, hookData. The fields the attestation service fills in later (nonce,
-- finalityThresholdExecuted, feeExecuted, expirationBlock) are left out on purpose.

-- ---------------------------------------------------------------------------------------
-- Parameters. Change the window here only; every later query reads this table.
-- ---------------------------------------------------------------------------------------
CREATE OR REPLACE TABLE cctp_portfolio.params AS
SELECT
  TIMESTAMP('2026-12-14 00:00:00+00') AS window_start,   -- burns counted from here (inclusive)
  TIMESTAMP('2026-12-21 00:00:00+00') AS window_end,     -- to here (exclusive)
  TIMESTAMP('2026-12-12 00:00:00+00') AS lookback_start, -- earliest burn searched for mints in the window
  24  AS expiry_hours,             -- Circle: expirationBlock is set about 24 h after attestation
  15  AS fast_delay_minutes,       -- Fast Transfer (minFinalityThreshold <= 1000) slower than this = DELAYED
  120 AS standard_delay_minutes,   -- Standard Transfer (2000) slower than this = DELAYED
  -- Common data cutoff: the earlier of the two chains' last block in cctp_portfolio.chain_days
  -- (made by 01). Records after it are ignored on both chains, so neither chain is judged on
  -- data the other does not have.
  (SELECT MIN(last_time) FROM (SELECT chain, MAX(last_block_time) AS last_time
                               FROM cctp_portfolio.chain_days GROUP BY chain)) AS data_cutoff,
  (SELECT COUNT(DISTINCT chain) FROM cctp_portfolio.chain_days) AS chains_with_block_data;

-- Stop here if the window is not covered by both chains' data.
SELECT IF(chains_with_block_data < 2 OR window_end > data_cutoff,
          ERROR('Window not covered: run 01 first, or move window_end before data_cutoff'),
          'window covered') AS window_check
FROM cctp_portfolio.params;

-- ---------------------------------------------------------------------------------------
-- Ethereum: one row per MessageSent from MessageTransmitterV2, paired with the
-- DepositForBurn that TokenMessengerV2 emits right after it in the same transaction.
-- ---------------------------------------------------------------------------------------
CREATE OR REPLACE TABLE cctp_portfolio.eth_burns AS
WITH ms AS (
  SELECT block_timestamp, block_number, transaction_hash, log_index,
         REGEXP_REPLACE(data, r'^0x', '') AS d
  FROM cctp_portfolio.eth_logs
  WHERE address = '0x81d40f21f12a8f0e3252bccb954d722d4c464b64'
    AND LOWER(topics[SAFE_OFFSET(0)]) = '0x8c5261668696ce22758910d05bab8f186d6eb247ceac2af2e82c7dc17669b036'
    AND COALESCE(removed, FALSE) = FALSE
), msg AS (
  SELECT *, SUBSTR(d, 129, 2 * SAFE_CAST(CONCAT('0x', SUBSTR(d, 113, 16)) AS INT64)) AS m
  FROM ms
), body AS (
  SELECT *, SUBSTR(m, 297) AS b FROM msg
), dfb AS (
  SELECT transaction_hash, log_index,
         SUBSTR(LOWER(topics[SAFE_OFFSET(2)]), -40) AS depositor,
         SAFE_CAST(CONCAT('0x', SUBSTR(REGEXP_REPLACE(data, r'^0x', ''), 49, 16)) AS INT64) AS dfb_amount
  FROM cctp_portfolio.eth_logs
  WHERE address = '0x28b5a0e9c621a5badaa536219b3a228c8168cf5d'
    AND LOWER(topics[SAFE_OFFSET(0)]) = '0x0c8c1cbdc5190613ebd485511d4e2812cfa45eecb79d845893331fedad5130a5'
    AND COALESCE(removed, FALSE) = FALSE
)
SELECT
  x.block_timestamp AS burn_time, x.block_number AS burn_block,
  x.transaction_hash AS burn_tx, x.log_index AS burn_log_index,
  SAFE_CAST(CONCAT('0x', SUBSTR(x.m, 9, 8))   AS INT64) AS source_domain,
  SAFE_CAST(CONCAT('0x', SUBSTR(x.m, 17, 8))  AS INT64) AS destination_domain,
  SUBSTR(x.m, 25, 64)                                    AS header_nonce,   -- expected all zeros
  SUBSTR(x.m, 89, 64)                                    AS sender,
  SAFE_CAST(CONCAT('0x', SUBSTR(x.m, 281, 8)) AS INT64)  AS min_finality_threshold,
  SUBSTR(x.b, 9, 64)                                     AS burn_token,
  SUBSTR(x.b, 73, 64)                                    AS mint_recipient,
  SAFE_CAST(CONCAT('0x', SUBSTR(x.b, 185, 16)) AS INT64) AS amount_raw,     -- 6 decimals
  SUBSTR(x.b, 137, 48) = REPEAT('0', 48)                 AS amount_fits,
  SUBSTR(x.b, 201, 64)                                   AS message_sender,
  SAFE_CAST(CONCAT('0x', SUBSTR(x.b, 313, 16)) AS INT64) AS max_fee_raw,
  SUBSTR(x.b, 329, 64) = REPEAT('0', 64)
    AND SUBSTR(x.b, 393, 64) = REPEAT('0', 64)
    AND SUBSTR(x.m, 25, 64) = REPEAT('0', 64)            AS relay_fields_empty, -- per contract code
  LENGTH(SUBSTR(x.b, 457)) / 2                           AS hook_data_bytes,
  LENGTH(x.m) >= 752                                     AS decode_ok,         -- 148 + 228 bytes minimum
  d.depositor,
  d.dfb_amount,
  TO_HEX(SHA256(FROM_HEX(CONCAT(
    SUBSTR(x.m, 9, 8), SUBSTR(x.m, 89, 64),
    SUBSTR(x.b, 1, 8), SUBSTR(x.b, 9, 64), SUBSTR(x.b, 73, 64), SUBSTR(x.b, 137, 64),
    SUBSTR(x.b, 201, 64), SUBSTR(x.b, 265, 64), SUBSTR(x.b, 457))))) AS fingerprint
FROM body x
LEFT JOIN dfb d
  ON d.transaction_hash = x.transaction_hash AND d.log_index = x.log_index + 1;

-- ---------------------------------------------------------------------------------------
-- Arbitrum: one row per MessageReceived (V2 and V1 legacy), with the MintAndWithdraw that
-- TokenMessengerV2 emits just before it in the same transaction.
-- MessageReceived V2 data = sourceDomain | sender | offset | length | messageBody
-- ---------------------------------------------------------------------------------------
CREATE OR REPLACE TABLE cctp_portfolio.arb_receipts AS
WITH mr AS (
  SELECT block_timestamp, block_number, transaction_hash, log_index, address,
         LOWER(topics[SAFE_OFFSET(0)]) AS topic0,
         LOWER(topics[SAFE_OFFSET(2)]) AS topic2,
         LOWER(topics[SAFE_OFFSET(3)]) AS topic3,
         REGEXP_REPLACE(data, r'^0x', '') AS d
  FROM cctp_portfolio.arb_logs
  WHERE LOWER(topics[SAFE_OFFSET(0)]) IN (
          '0xff48c13eda96b1cceacc6b9edeedc9e9db9d6226afbc30146b720c19d3addb1c',   -- V2
          '0x58200b4c34ae05ee816d710053fff3fb75af4395915d3d2a771b24aa10e3cc5d')   -- V1 legacy
    AND COALESCE(removed, FALSE) = FALSE
), v2 AS (
  SELECT *, SUBSTR(d, 257, 2 * SAFE_CAST(CONCAT('0x', SUBSTR(d, 241, 16)) AS INT64)) AS b
  FROM mr
), maw AS (
  SELECT transaction_hash, log_index,
         SUBSTR(LOWER(topics[SAFE_OFFSET(1)]), -40) AS maw_recipient,
         SUBSTR(LOWER(topics[SAFE_OFFSET(2)]), -40) AS maw_token,
         SAFE_CAST(CONCAT('0x', SUBSTR(REGEXP_REPLACE(data, r'^0x', ''), 49, 16))  AS INT64) AS maw_amount_net,
         SAFE_CAST(CONCAT('0x', SUBSTR(REGEXP_REPLACE(data, r'^0x', ''), 113, 16)) AS INT64) AS maw_fee
  FROM cctp_portfolio.arb_logs
  WHERE address = '0x28b5a0e9c621a5badaa536219b3a228c8168cf5d'
    AND LOWER(topics[SAFE_OFFSET(0)]) = '0x50c55e915134d457debfa58eb6f4342956f8b0616d51a89a3659360178e1ab63'
    AND COALESCE(removed, FALSE) = FALSE
), joined AS (
  SELECT v.*, w.maw_recipient, w.maw_token, w.maw_amount_net, w.maw_fee
  FROM v2 v
  LEFT JOIN maw w
    ON w.transaction_hash = v.transaction_hash AND w.log_index < v.log_index
  QUALIFY ROW_NUMBER() OVER (PARTITION BY v.transaction_hash, v.log_index
                             ORDER BY w.log_index DESC) = 1
)
SELECT
  block_timestamp AS mint_time, block_number AS mint_block,
  transaction_hash AS mint_tx, log_index AS mint_log_index,
  CASE WHEN topic0 = '0xff48c13eda96b1cceacc6b9edeedc9e9db9d6226afbc30146b720c19d3addb1c'
            AND address = '0x81d40f21f12a8f0e3252bccb954d722d4c464b64' THEN 'v2'
       WHEN topic0 = '0x58200b4c34ae05ee816d710053fff3fb75af4395915d3d2a771b24aa10e3cc5d'
            AND address = '0xc30362313fbba5cf9163f0bb16a0e01f01a896ca' THEN 'v1_legacy'
       ELSE 'other' END                                  AS cctp_version,
  SAFE_CAST(CONCAT('0x', SUBSTR(d, 57, 8)) AS INT64)     AS source_domain,
  topic2                                                 AS nonce,          -- bytes32 in V2, uint64 in V1
  SAFE_CAST(CONCAT('0x', SUBSTR(topic3, -8)) AS INT64)   AS finality_threshold_executed,  -- V2 only
  SUBSTR(d, 65, 64)                                      AS sender,
  SUBSTR(b, 9, 64)                                       AS burn_token,
  SUBSTR(b, 73, 64)                                      AS mint_recipient,
  SAFE_CAST(CONCAT('0x', SUBSTR(b, 185, 16)) AS INT64)   AS amount_raw,
  SAFE_CAST(CONCAT('0x', SUBSTR(b, 313, 16)) AS INT64)   AS max_fee_raw,
  SAFE_CAST(CONCAT('0x', SUBSTR(b, 377, 16)) AS INT64)   AS fee_executed_raw,
  LENGTH(SUBSTR(b, 457)) / 2                             AS hook_data_bytes,
  LENGTH(b) >= 456                                       AS decode_ok,
  maw_recipient, maw_token, maw_amount_net, maw_fee,
  TO_HEX(SHA256(FROM_HEX(CONCAT(
    SUBSTR(d, 57, 8), SUBSTR(d, 65, 64),
    SUBSTR(b, 1, 8), SUBSTR(b, 9, 64), SUBSTR(b, 73, 64), SUBSTR(b, 137, 64),
    SUBSTR(b, 201, 64), SUBSTR(b, 265, 64), SUBSTR(b, 457))))) AS fingerprint
FROM joined;
