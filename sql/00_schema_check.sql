-- 00_schema_check.sql
-- Purpose: confirm the column names the later queries rely on, before any large scan.
-- Cost: metadata only (INFORMATION_SCHEMA), close to 0 bytes.
-- Run it, then compare the output with the "Expected columns" list in docs/RUNBOOK.md.

SELECT 'ethereum' AS chain, table_name, column_name, data_type
FROM `bigquery-public-data.goog_blockchain_ethereum_mainnet_us.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name IN ('logs', 'blocks')
UNION ALL
SELECT 'arbitrum' AS chain, table_name, column_name, data_type
FROM `bigquery-public-data.goog_blockchain_arbitrum_one_us.INFORMATION_SCHEMA.COLUMNS`
WHERE table_name IN ('logs', 'blocks')
ORDER BY chain, table_name, column_name;
