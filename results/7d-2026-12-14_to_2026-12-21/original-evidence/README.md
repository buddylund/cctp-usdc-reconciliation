# Original evidence: 7-day run (as received, 2026-12-24)

Files exactly as exported from the first real-data run, kept unchanged for the record. They predate
revisions 3 and 4, so:

- 154 undecoded messages on each chain appear as DATA_INCOMPLETE. Revision 3 classifies them as
  UNSUPPORTED (non-TokenMessengerV2 senders).
- `validation_results.csv` and `validation_summary.md` come from the revision 2 validator.
- `05_match_classify_as_received.sql` is the file included in the evidence package (line endings
  normalised). It still uses the CTE name `groups`; the founder renamed it in the BigQuery console
  for the actual run, and the repository uses `fingerprint_groups`.

The burn-side outputs (`daily_summary.csv`, `settlement_stats.csv`, `fees.csv`) were later confirmed
byte-for-byte identical after revision 3, and are copied unchanged into the parent folder.
