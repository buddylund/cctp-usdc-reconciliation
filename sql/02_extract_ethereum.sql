-- 02_extract_ethereum.sql
-- Purpose: copy only the CCTP V2 burn-side logs on Ethereum into a small table in your own
-- project, so every later query reads a few MB instead of the public table.
-- Cost: Google partitions these tables by MONTH, so this reads the selected columns for the
-- whole December partition even though we keep only a few thousand rows. DRY-RUN FIRST and
-- write down the "This query will process ..." figure in docs/RUN_LOG.md.
-- Stop rule: if the estimate is over 400 GB, do not run it; report the figure instead.
--
-- Contracts (same address on Ethereum and Arbitrum, from Circle's contract-addresses page):
--   MessageTransmitterV2 0x81d40f21f12a8f0e3252bccb954d722d4c464b64
--   TokenMessengerV2     0x28b5a0e9c621a5badaa536219b3a228c8168cf5d
-- Event topics (keccak-256 of the signatures in circlefin/evm-cctp-contracts, src/v2):
--   MessageSent(bytes)                                                          0x8c5261668696ce22758910d05bab8f186d6eb247ceac2af2e82c7dc17669b036
--   DepositForBurn(address,uint256,address,bytes32,uint32,bytes32,bytes32,uint256,uint32,bytes)
--                                                                               0x0c8c1cbdc5190613ebd485511d4e2812cfa45eecb79d845893331fedad5130a5
--
-- If 00_schema_check showed no `removed` column, delete `removed,` below.

CREATE OR REPLACE TABLE cctp_portfolio.eth_logs AS
SELECT block_timestamp, block_number, transaction_hash, log_index,
       LOWER(address) AS address, topics, LOWER(data) AS data, removed
FROM `bigquery-public-data.goog_blockchain_ethereum_mainnet_us.logs`
WHERE block_timestamp >= TIMESTAMP('2026-12-01')
  AND block_timestamp <  TIMESTAMP('2027-01-01')
  AND LOWER(address) IN ('0x81d40f21f12a8f0e3252bccb954d722d4c464b64',
                         '0x28b5a0e9c621a5badaa536219b3a228c8168cf5d')
  AND LOWER(topics[SAFE_OFFSET(0)]) IN (
        '0x8c5261668696ce22758910d05bab8f186d6eb247ceac2af2e82c7dc17669b036',
        '0x0c8c1cbdc5190613ebd485511d4e2812cfa45eecb79d845893331fedad5130a5');
