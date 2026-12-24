-- 01_freshness_and_gaps.sql
-- Purpose: record, per chain and day, the blocks present and any missing block numbers
-- (inside a day and across the boundary with the previous day). 04 takes the common data
-- cutoff from this table, and 05 marks transfers that depend on a day with missing blocks as
-- DATA_INCOMPLETE.
-- Cost: December partition of the two blocks tables, two columns each. Dry-run first.
-- Run this after creating the cctp_portfolio dataset. Then export the final SELECT as
-- results/<run folder>/freshness_and_gaps.csv.

CREATE OR REPLACE TABLE cctp_portfolio.chain_days AS
WITH per_day AS (
  SELECT 'ethereum' AS chain, DATE(block_timestamp) AS day,
         COUNT(*) AS blocks_seen, MIN(block_number) AS first_block, MAX(block_number) AS last_block,
         MAX(block_timestamp) AS last_block_time
  FROM `bigquery-public-data.goog_blockchain_ethereum_mainnet_us.blocks`
  WHERE block_timestamp >= TIMESTAMP('2026-12-01') AND block_timestamp < TIMESTAMP('2027-01-01')
  GROUP BY day
  UNION ALL
  SELECT 'arbitrum' AS chain, DATE(block_timestamp) AS day,
         COUNT(*) AS blocks_seen, MIN(block_number) AS first_block, MAX(block_number) AS last_block,
         MAX(block_timestamp) AS last_block_time
  FROM `bigquery-public-data.goog_blockchain_arbitrum_one_us.blocks`
  WHERE block_timestamp >= TIMESTAMP('2026-12-01') AND block_timestamp < TIMESTAMP('2027-01-01')
  GROUP BY day
)
SELECT *,
  (last_block - first_block + 1) - blocks_seen
    + GREATEST(COALESCE(first_block - LAG(last_block) OVER (PARTITION BY chain ORDER BY day) - 1, 0), 0)
    AS missing_blocks
FROM per_day;

SELECT * FROM cctp_portfolio.chain_days ORDER BY chain, day;
