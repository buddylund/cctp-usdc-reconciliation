-- 06_outputs.sql
-- Purpose: the result tables the dashboard and the validation script read.
-- Run ONE query at a time (highlight it, then Run) and save each result as CSV with the file
-- name shown above it, into results/<window folder>/. Cost: tiny (reads cctp_portfolio tables).

-- ===== daily_summary.csv : burns per day in the window, by transfer class ===============
-- Confirmed, inferred and unresolved are counted separately; only confirmed + inferred settle.
SELECT DATE(burn_time) AS day, transfer_class,
       COUNT(*) AS burns,
       ROUND(SUM(amount_usdc), 2) AS usdc_burned,
       COUNTIF(status IN ('MATCHED', 'DELAYED') AND match_confidence = 'confirmed') AS settled_confirmed,
       COUNTIF(status IN ('MATCHED', 'DELAYED') AND match_confidence = 'inferred') AS settled_inferred,
       COUNTIF(status = 'UNRESOLVED') AS unresolved,
       ROUND(SAFE_DIVIDE(COUNTIF(status IN ('MATCHED', 'DELAYED') AND match_confidence = 'confirmed'), COUNT(*)), 4) AS confirmed_rate
FROM cctp_portfolio.transfers
WHERE record_type = 'burn'
GROUP BY day, transfer_class
ORDER BY day, transfer_class;

-- ===== status_summary.csv : every record, by type, status and match confidence =========
SELECT record_type, status, COALESCE(match_confidence, '') AS match_confidence,
       COUNT(*) AS records, ROUND(SUM(amount_usdc), 2) AS usdc
FROM cctp_portfolio.transfers
GROUP BY record_type, status, match_confidence
ORDER BY record_type, status, match_confidence;

-- ===== settlement_stats.csv : time from burn to mint, by match confidence ==============
SELECT transfer_class, match_confidence,
       COUNT(*) AS settled,
       ROUND(APPROX_QUANTILES(settle_minutes, 100)[OFFSET(50)], 2) AS median_minutes,
       ROUND(APPROX_QUANTILES(settle_minutes, 100)[OFFSET(95)], 2) AS p95_minutes,
       ROUND(MAX(settle_minutes), 2) AS max_minutes,
       COUNTIF(settled_after_window) AS settled_after_window
FROM cctp_portfolio.transfers
WHERE record_type = 'burn' AND status IN ('MATCHED', 'DELAYED')
GROUP BY transfer_class, match_confidence
ORDER BY transfer_class, match_confidence;

-- ===== fees.csv : destination fees actually executed (feeExecuted) =====================
-- Fees paid up front through TokenMessengerWithFees are not in the message and are not
-- counted here; via_fees_burns shows how many burns used that contract.
SELECT transfer_class, match_confidence,
       COUNT(*) AS settled,
       COUNTIF(fee_usdc > 0) AS burns_with_fee,
       ROUND(SUM(fee_usdc), 2) AS fees_usdc,
       ROUND(SAFE_DIVIDE(SUM(fee_usdc), SUM(amount_usdc)) * 10000, 3) AS fee_bps_of_volume,
       COUNTIF(via_fees_contract) AS via_fees_burns,
       COUNTIF(has_hook) AS burns_with_hook
FROM cctp_portfolio.transfers
WHERE record_type = 'burn' AND status IN ('MATCHED', 'DELAYED')
GROUP BY transfer_class, match_confidence
ORDER BY transfer_class, match_confidence;

-- ===== exceptions_summary.csv : TOTAL exception counts (never capped) ==================
SELECT status, record_type, COALESCE(match_confidence, '') AS match_confidence,
       COUNT(*) AS records, ROUND(SUM(amount_usdc), 2) AS usdc
FROM cctp_portfolio.transfers
WHERE NOT (status = 'MATCHED' AND record_type = 'burn' AND match_confidence = 'confirmed'
           AND NOT COALESCE(settled_after_window, FALSE))
GROUP BY status, record_type, match_confidence
ORDER BY status, record_type, match_confidence;

-- ===== exceptions.csv : exception rows, capped at 2,000 (see run_metadata for counts) ===
SELECT status, record_type, reason, match_confidence,
       burn_time, burn_tx, mint_time, mint_tx, nonce,
       amount_usdc, fee_usdc, transfer_class, ROUND(settle_minutes, 2) AS settle_minutes,
       ROUND(age_hours_at_cutoff, 1) AS age_hours_at_cutoff, candidate_source_tx
FROM cctp_portfolio.transfers
WHERE NOT (status = 'MATCHED' AND record_type = 'burn' AND match_confidence = 'confirmed'
           AND NOT COALESCE(settled_after_window, FALSE))
-- In-scope rows first, so the cap only ever cuts UNSUPPORTED rows while in-scope rows < 2,000
ORDER BY status = 'UNSUPPORTED', status, COALESCE(burn_time, mint_time), COALESCE(burn_tx, mint_tx)
LIMIT 2000;

-- ===== validation_sample.csv : rows for scripts/validate_sample.py =====================
-- 30 confirmed matches, up to 20 inferred, up to 20 unresolved, up to 20 per other exception
-- status. FARM_FINGERPRINT makes the choice repeatable.
WITH t AS (
  SELECT *,
    CASE WHEN record_type = 'burn' AND status IN ('MATCHED', 'DELAYED') AND match_confidence = 'confirmed' THEN 'matched_confirmed'
         WHEN record_type = 'burn' AND status IN ('MATCHED', 'DELAYED') AND match_confidence = 'inferred' THEN 'matched_inferred'
         WHEN status = 'UNRESOLVED' THEN 'unresolved'
         ELSE CONCAT('exception_', LOWER(status)) END AS stratum
  FROM cctp_portfolio.transfers
  WHERE record_type IN ('burn', 'mint_unresolved', 'mint_candidate_before_lookback', 'mint_no_candidate_in_extract')
)
SELECT stratum, record_type, status, burn_tx, mint_tx, nonce, amount_usdc, fee_usdc, candidate_source_tx
FROM t
QUALIFY ROW_NUMBER() OVER (PARTITION BY stratum
          ORDER BY FARM_FINGERPRINT(COALESCE(burn_tx, mint_tx))) <=
        CASE WHEN stratum = 'matched_confirmed' THEN 30 ELSE 20 END
ORDER BY stratum;

-- ===== run_metadata.csv : what this run covered ========================================
SELECT p.window_start, p.window_end, p.lookback_start, p.data_cutoff,
       p.expiry_hours, p.fast_delay_minutes, p.standard_delay_minutes,
       (SELECT COUNT(*) FROM cctp_portfolio.eth_logs) AS eth_logs_extracted,
       (SELECT COUNT(*) FROM cctp_portfolio.arb_logs) AS arb_logs_extracted,
       (SELECT COUNTIF(chain = 'ethereum' AND missing_blocks > 0) FROM cctp_portfolio.chain_days) AS eth_gap_days,
       (SELECT COUNTIF(chain = 'arbitrum' AND missing_blocks > 0) FROM cctp_portfolio.chain_days) AS arb_gap_days,
       (SELECT COUNTIF(record_type = 'burn') FROM cctp_portfolio.transfers) AS burns_in_window,
       x.exceptions_total,
       LEAST(x.exceptions_total, 2000) AS exceptions_exported,
       GREATEST(x.exceptions_total - 2000, 0) AS exceptions_truncated,
       CURRENT_TIMESTAMP() AS generated_at
FROM cctp_portfolio.params p
CROSS JOIN (SELECT COUNT(*) AS exceptions_total FROM cctp_portfolio.transfers
            WHERE NOT (status = 'MATCHED' AND record_type = 'burn' AND match_confidence = 'confirmed'
                       AND NOT COALESCE(settled_after_window, FALSE))) x;
