-- 03_extract_arbitrum.sql
-- Purpose: copy only the CCTP mint-side logs on Arbitrum (V2, plus V1 legacy for context).
-- Cost: monthly partitions again; Arbitrum emits far more logs than Ethereum, so this is the
-- largest scan in the project. DRY-RUN FIRST, record the figure, stop if over 400 GB.
--
-- V2 (same addresses as Ethereum):
--   MessageTransmitterV2 0x81d40f21f12a8f0e3252bccb954d722d4c464b64
--   TokenMessengerV2     0x28b5a0e9c621a5badaa536219b3a228c8168cf5d
-- V1 legacy on Arbitrum (Circle CCTP V1 page; burns disabled since 2026-12-01, old burns can
-- still be redeemed):
--   MessageTransmitter   0xc30362313fbba5cf9163f0bb16a0e01f01a896ca
--   TokenMessenger       0x19330d10d9cc8751218eaf51e8885d058642e08a
-- Event topics:
--   V2 MessageReceived(address,uint32,bytes32,bytes32,uint32,bytes) 0xff48c13eda96b1cceacc6b9edeedc9e9db9d6226afbc30146b720c19d3addb1c
--   V2 MintAndWithdraw(address,uint256,address,uint256)             0x50c55e915134d457debfa58eb6f4342956f8b0616d51a89a3659360178e1ab63
--   V1 MessageReceived(address,uint32,uint64,bytes32,bytes)         0x58200b4c34ae05ee816d710053fff3fb75af4395915d3d2a771b24aa10e3cc5d
--   V1 MintAndWithdraw(address,uint256,address)                     0x1b2a7ff080b8cb6ff436ce0372e399692bbfb6d4ae5766fd8d58a7b8cc6142e6
--
-- If 00_schema_check showed no `removed` column, delete `removed,` below.

CREATE OR REPLACE TABLE cctp_portfolio.arb_logs AS
SELECT block_timestamp, block_number, transaction_hash, log_index,
       LOWER(address) AS address, topics, LOWER(data) AS data, removed
FROM `bigquery-public-data.goog_blockchain_arbitrum_one_us.logs`
WHERE block_timestamp >= TIMESTAMP('2026-12-01')
  AND block_timestamp <  TIMESTAMP('2027-01-01')
  AND LOWER(address) IN ('0x81d40f21f12a8f0e3252bccb954d722d4c464b64',
                         '0x28b5a0e9c621a5badaa536219b3a228c8168cf5d',
                         '0xc30362313fbba5cf9163f0bb16a0e01f01a896ca',
                         '0x19330d10d9cc8751218eaf51e8885d058642e08a')
  AND LOWER(topics[SAFE_OFFSET(0)]) IN (
        '0xff48c13eda96b1cceacc6b9edeedc9e9db9d6226afbc30146b720c19d3addb1c',
        '0x50c55e915134d457debfa58eb6f4342956f8b0616d51a89a3659360178e1ab63',
        '0x58200b4c34ae05ee816d710053fff3fb75af4395915d3d2a771b24aa10e3cc5d',
        '0x1b2a7ff080b8cb6ff436ce0372e399692bbfb6d4ae5766fd8d58a7b8cc6142e6');
