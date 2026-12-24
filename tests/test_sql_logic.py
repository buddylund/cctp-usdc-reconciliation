"""Run the BigQuery SQL (04, 05, 06) locally in DuckDB on synthetic CCTP V2 logs.

The synthetic logs are encoded byte-for-byte from the layouts in Circle's contracts
(MessageV2._formatMessage, BurnMessageV2._formatMessage, and the ABI-encoded event data), not
from the SQL, so a wrong offset in the SQL makes these tests fail. The data is invented; it is
test input only and never appears in results/.

Run:  pip install duckdb sqlglot pytest  &&  pytest -q tests
"""
from __future__ import annotations

import re
from datetime import datetime, timedelta, timezone
from pathlib import Path

import duckdb
import pytest
import sqlglot

ROOT = Path(__file__).resolve().parents[1]
MT_V2 = "81d40f21f12a8f0e3252bccb954d722d4c464b64"
TM_V2 = "28b5a0e9c621a5badaa536219b3a228c8168cf5d"
MT_V1_ARB = "c30362313fbba5cf9163f0bb16a0e01f01a896ca"
ETH_USDC = "a0b86991c6218b36c1d19d4a2e9eb0ce3606eb48"
ARB_USDC = "af88d065e77c8cc2239327c5edb3a432268e5831"
T_MSG_SENT = "0x8c5261668696ce22758910d05bab8f186d6eb247ceac2af2e82c7dc17669b036"
T_DFB = "0x0c8c1cbdc5190613ebd485511d4e2812cfa45eecb79d845893331fedad5130a5"
T_MR2 = "0xff48c13eda96b1cceacc6b9edeedc9e9db9d6226afbc30146b720c19d3addb1c"
T_MAW2 = "0x50c55e915134d457debfa58eb6f4342956f8b0616d51a89a3659360178e1ab63"
T_MR1 = "0x58200b4c34ae05ee816d710053fff3fb75af4395915d3d2a771b24aa10e3cc5d"


# ---------- encoders (follow the Solidity layouts) ----------
def u(n: int, size: int) -> str:
    return format(n, "x").rjust(size * 2, "0")


def b32_addr(addr: str) -> str:
    return addr.rjust(64, "0")


def burn_body(amount, recipient, sender, max_fee, fee_executed=0, expiration=0, hook=""):
    return (u(1, 4) + b32_addr(ETH_USDC) + b32_addr(recipient) + u(amount, 32) + b32_addr(sender)
            + u(max_fee, 32) + u(fee_executed, 32) + u(expiration, 32) + hook)


def message(body, min_fin, nonce=0, fin_exec=0, src=0, dst=3, sender=TM_V2):
    return (u(1, 4) + u(src, 4) + u(dst, 4) + u(nonce, 32) + b32_addr(sender) + b32_addr(sender)
            + "0" * 64 + u(min_fin, 4) + u(fin_exec, 4) + body)


def abi_bytes(hexstr: str) -> str:
    n = len(hexstr) // 2
    pad = (-len(hexstr)) % 64
    return u(n, 32) + hexstr + "0" * pad


T0 = datetime(2026, 12, 14, tzinfo=timezone.utc)


class Chain:
    def __init__(self):
        self.rows = []
        self.tx = 0

    def new_tx(self):
        self.tx += 1
        return "0x" + u(self.tx, 32)

    def log(self, ts, tx, idx, addr, topics, data):
        self.rows.append((ts, 1, tx, idx, addr, topics, "0x" + data, False))


def burn(eth, ts, amount, recipient="11" * 20, sender="22" * 20, max_fee=0, min_fin=2000, hook="",
         token=ETH_USDC, dfb_amount=None):
    tx = eth.new_tx()
    body = burn_body(amount, recipient, sender, max_fee, hook=hook)
    if token != ETH_USDC:
        body = u(1, 4) + b32_addr(token) + body[72:]
    eth.log(ts, tx, 5, MT_V2, [T_MSG_SENT], u(32, 32) + abi_bytes(message(body, min_fin)))
    eth.log(ts, tx, 6, TM_V2, [T_DFB, "0x" + b32_addr(token), "0x" + b32_addr(sender), "0x" + u(min_fin, 32)],
            u(dfb_amount if dfb_amount is not None else amount, 32) + "0" * 64)
    return tx


def mint(arb, ts, amount, recipient="11" * 20, sender="22" * 20, max_fee=0, fee=0, nonce=1,
         fin=2000, hook="", net_override=None):
    tx = arb.new_tx()
    body = burn_body(amount, recipient, sender, max_fee, fee_executed=fee, expiration=999, hook=hook)
    arb.log(ts, tx, 3, TM_V2, [T_MAW2, "0x" + b32_addr(recipient), "0x" + b32_addr(ARB_USDC)],
            u(net_override if net_override is not None else amount - fee, 32) + u(fee, 32))
    arb.log(ts, tx, 4, MT_V2, [T_MR2, "0x" + "ab" * 32, "0x" + u(nonce, 32), "0x" + u(fin, 32)],
            u(0, 32) + b32_addr(TM_V2) + u(96, 32) + abi_bytes(body))
    return tx


def build_fixture():
    eth, arb = Chain(), Chain()
    h = lambda x: T0 + timedelta(hours=x)
    m = lambda x: timedelta(minutes=x)
    cases = {}
    cases["fast_ok"] = burn(eth, h(1), 1_000_000_000, max_fee=500_000, min_fin=1000)
    mint(arb, h(1) + m(1), 1_000_000_000, max_fee=500_000, fee=100_000, nonce=101, fin=1000)
    cases["slow"] = burn(eth, h(2), 5_000_000, recipient="33" * 20)
    mint(arb, h(2) + m(300), 5_000_000, recipient="33" * 20, nonce=102)
    cases["pending"] = burn(eth, h(6 * 24 + 20), 7_000_000, recipient="44" * 20)
    cases["overdue"] = burn(eth, h(24), 8_000_000, recipient="55" * 20)
    cases["mismatch"] = burn(eth, h(30), 9_000_000, recipient="66" * 20)
    mint(arb, h(30) + m(15), 9_000_000, recipient="66" * 20, nonce=103, net_override=8_000_000)
    # Duplicates with equal counts: inferred, not confirmed
    cases["dup1"] = burn(eth, h(40), 1_000_000, recipient="77" * 20)
    cases["dup2"] = burn(eth, h(41), 1_000_000, recipient="77" * 20)
    mint(arb, h(40) + m(16), 1_000_000, recipient="77" * 20, nonce=104)
    mint(arb, h(41) + m(17), 1_000_000, recipient="77" * 20, nonce=105)
    # Duplicates with unequal counts (2 burns, 1 mint): unresolved
    cases["short1"] = burn(eth, h(44), 1_500_000, recipient="78" * 20)
    cases["short2"] = burn(eth, h(45), 1_500_000, recipient="78" * 20)
    cases["short_mint"] = mint(arb, h(44) + m(15), 1_500_000, recipient="78" * 20, nonce=111)
    # Identical transfer crossing the lookback boundary: an older identical burn (before
    # lookback_start, not searched) is minted inside the range -> 1 burn, 2 mints -> unresolved
    burn(eth, h(-49), 2_500_000, recipient="79" * 20)
    cases["cross"] = burn(eth, h(3), 2_500_000, recipient="79" * 20)
    mint(arb, h(3) + m(20), 2_500_000, recipient="79" * 20, nonce=112)
    cases["cross_old_mint"] = mint(arb, h(4), 2_500_000, recipient="79" * 20, nonce=113)
    # Out-of-order settlement of two different transfers: B settles before A, both confirmed
    cases["ooo_a"] = burn(eth, h(50), 2_000_000, recipient="7a" * 20)
    cases["ooo_b"] = burn(eth, h(50.1), 2_100_000, recipient="7b" * 20)
    mint(arb, h(50.2), 2_100_000, recipient="7b" * 20, nonce=114)
    mint(arb, h(51), 2_000_000, recipient="7a" * 20, nonce=115)
    cases["prewindow"] = burn(eth, h(-0.2), 2_000_000, recipient="88" * 20)
    cases["prewindow_mint"] = mint(arb, h(0.1), 2_000_000, recipient="88" * 20, nonce=106)
    cases["after_window"] = burn(eth, h(7 * 24 - 0.1), 3_000_000, recipient="99" * 20)
    mint(arb, h(7 * 24 + 0.2), 3_000_000, recipient="99" * 20, nonce=107)
    cases["orphan_mint"] = mint(arb, h(52), 4_000_000, recipient="aa" * 20, nonce=108)
    cases["hook"] = burn(eth, h(60), 6_000_000, recipient="bb" * 20, hook="deadbeef" * 3)
    mint(arb, h(60) + m(14), 6_000_000, recipient="bb" * 20, nonce=109, hook="deadbeef" * 3)
    cases["non_usdc"] = burn(eth, h(70), 1_000, token="cc" * 20)
    tx = arb.new_tx()  # V1 legacy redemption
    arb.log(h(80), tx, 2, MT_V1_ARB, [T_MR1, "0x" + "ab" * 32, "0x" + u(5, 32)],
            u(0, 32) + b32_addr("19330d10d9cc8751218eaf51e8885d058642e08a") + u(96, 32) + abi_bytes("00" * 132))
    cases["v1"] = tx
    # A burn whose only mint lands after the common cutoff: the mint is ignored
    cases["late_mint_burn"] = burn(eth, h(6 * 24 + 22), 1_200_000, recipient="f1" * 20)
    mint(arb, h(7 * 24 + 11), 1_200_000, recipient="f1" * 20, nonce=116)
    # --- Undecoded-message scope (review of the 7-day run) ---
    other = "ec0a380c2e31894809640ecf3f6ded476a5ab7a2"   # a sender contract outside TokenMessengerV2
    tx = eth.new_tx()   # valid V2 message from another sender, non-burn body
    eth.log(h(90), tx, 1, MT_V2, [T_MSG_SENT], u(32, 32) + abi_bytes(message("ab" * 40, 2000, sender=other)))
    cases["eth_other_sender"] = tx
    tx = arb.new_tx()
    arb.log(h(90.2), tx, 1, MT_V2, [T_MR2, "0x" + "ab" * 32, "0x" + u(117, 32), "0x" + u(2000, 32)],
            u(0, 32) + b32_addr(other) + u(96, 32) + abi_bytes("ab" * 40))
    cases["arb_other_sender"] = tx
    tx = eth.new_tx()   # genuine failure: TokenMessengerV2 sender, body too short for a burn
    eth.log(h(91), tx, 1, MT_V2, [T_MSG_SENT], u(32, 32) + abi_bytes(message("ab" * 40, 2000)))
    cases["eth_tm_short_body"] = tx
    tx = arb.new_tx()
    arb.log(h(91.2), tx, 1, MT_V2, [T_MR2, "0x" + "ab" * 32, "0x" + u(118, 32), "0x" + u(2000, 32)],
            u(0, 32) + b32_addr(TM_V2) + u(96, 32) + abi_bytes("ab" * 40))
    cases["arb_tm_short_body"] = tx
    tx = eth.new_tx()   # genuine failure: header itself truncated (60 bytes)
    eth.log(h(92), tx, 1, MT_V2, [T_MSG_SENT], u(32, 32) + abi_bytes(message("", 2000)[:120]))
    cases["eth_truncated_header"] = tx
    # --- Late redemption: source burn in the extracted data but before lookback_start ---
    cases["old_source_burn"] = burn(eth, h(-9 * 24), 3_300_000, recipient="5c" * 20)
    cases["old_source_mint"] = mint(arb, h(54), 3_300_000, recipient="5c" * 20, nonce=119)
    # Real-data case (0.50 USDC, mint 0x48a1442d...): identical content burned twice before the
    # lookback; the true source is the earlier one, but content matching picks the latest.
    cases["true_old_source"] = burn(eth, h(-10 * 24), 500_000, recipient="5d" * 20)
    cases["decoy_old_source"] = burn(eth, h(-6 * 24), 500_000, recipient="5d" * 20)
    cases["repeat_content_mint"] = mint(arb, h(56), 500_000, recipient="5d" * 20, nonce=120)
    return eth, arb, cases


# Block coverage per chain and day (what 01_freshness_and_gaps.sql produces).
# Common cutoff = earlier last block = Ethereum 2026-12-21 10:00 UTC.
def chain_days(arb_gap_day=None, eth_last="2026-12-21 10:00:00+00", arb_last="2026-12-21 12:00:00+00"):
    rows = []
    for chain, last in (("ethereum", eth_last), ("arbitrum", arb_last)):
        for d in range(10, int(last[8:10]) + 1):
            day = f"2026-12-{d:02d}"
            last_time = last if d == int(last[8:10]) else f"{day} 23:59:59+00"
            gap = 5 if (chain == "arbitrum" and day == arb_gap_day) else 0
            rows.append((chain, day, 1000, 0, 999, last_time, gap))
    return rows


# ---------- BigQuery -> DuckDB ----------
def to_duckdb(sql: str) -> list[str]:
    out = []
    for stmt in sqlglot.parse(sql, read="bigquery"):
        if stmt is None:
            continue
        s = stmt.sql(dialect="duckdb")
        # DuckDB: hash bytes the same way on both sides; exact digest does not matter for tests.
        s = s.replace("UNHEX(", "(").replace("FROM_HEX(", "(")
        out.append(s)
    return out


def make_db(arb_gap_day=None, **days_kw):
    eth, arb, cases = build_fixture()
    con = duckdb.connect()
    con.execute("CREATE SCHEMA cctp_portfolio")
    for name, chain in (("eth_logs", eth), ("arb_logs", arb)):
        con.execute(f"CREATE TABLE cctp_portfolio.{name} (block_timestamp TIMESTAMPTZ, block_number BIGINT, "
                    "transaction_hash VARCHAR, log_index BIGINT, address VARCHAR, topics VARCHAR[], "
                    "data VARCHAR, removed BOOLEAN)")
        con.executemany(f"INSERT INTO cctp_portfolio.{name} VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                        [(r[0], r[1], r[2], r[3], "0x" + r[4], r[5], r[6], r[7]) for r in chain.rows])
    con.execute("CREATE TABLE cctp_portfolio.chain_days (chain VARCHAR, day DATE, blocks_seen BIGINT, "
                "first_block BIGINT, last_block BIGINT, last_block_time TIMESTAMPTZ, missing_blocks BIGINT)")
    con.executemany("INSERT INTO cctp_portfolio.chain_days VALUES (?, ?, ?, ?, ?, ?, ?)",
                    chain_days(arb_gap_day, **days_kw))
    for f in ("04_decode.sql", "05_match_classify.sql"):
        for s in to_duckdb((ROOT / "sql" / f).read_text()):
            con.execute(s).fetchall()  # fetch, so a guard SELECT is evaluated
    return con, cases


@pytest.fixture(scope="module")
def db():
    return make_db()


def outputs(con):
    """Run 06_outputs.sql; return {name: rows} for the queries DuckDB supports."""
    names = ["daily_summary", "status_summary", "settlement_stats", "fees", "exceptions_summary",
             "exceptions", "validation_sample", "run_metadata"]
    out = {}
    for name, s in zip(names, to_duckdb((ROOT / "sql" / "06_outputs.sql").read_text())):
        if name == "validation_sample":  # FARM_FINGERPRINT is BigQuery-only
            continue
        out[name] = con.execute(s).fetchdf()
    return out


def status_of(con, burn_tx):
    return con.execute("SELECT status FROM cctp_portfolio.transfers WHERE burn_tx = ? AND record_type = 'burn'",
                       [burn_tx]).fetchone()




def conf_of(con, burn_tx):
    return con.execute("SELECT status, match_confidence FROM cctp_portfolio.transfers "
                       "WHERE burn_tx = ? AND record_type = 'burn'", [burn_tx]).fetchone()


# ---------- decoding ----------
def test_source_relay_fields_are_empty(db):
    con, _ = db
    assert con.execute("SELECT COUNT(*) FROM cctp_portfolio.eth_burns WHERE decode_ok AND sender = ? AND NOT relay_fields_empty", ["0" * 24 + TM_V2]).fetchone()[0] == 0


def test_decoded_values(db):
    con, cases = db
    row = con.execute("SELECT amount_raw, max_fee_raw, min_finality_threshold, destination_domain, depositor "
                      "FROM cctp_portfolio.eth_burns WHERE burn_tx = ?", [cases["fast_ok"]]).fetchone()
    assert row == (1_000_000_000, 500_000, 1000, 3, "22" * 20)
    r = con.execute("SELECT amount_raw, fee_executed_raw, maw_amount_net, maw_fee, finality_threshold_executed, source_domain "
                    "FROM cctp_portfolio.arb_receipts WHERE nonce = ?", ["0x" + u(101, 32)]).fetchone()
    assert r == (1_000_000_000, 100_000, 999_900_000, 100_000, 1000, 0)


# ---------- statuses ----------
@pytest.mark.parametrize("case,expected", [
    ("fast_ok", ("MATCHED", "confirmed")), ("slow", ("DELAYED", "confirmed")),
    ("pending", ("PENDING", "no_mint")), ("mismatch", ("MISMATCHED", "confirmed")),
    ("after_window", ("MATCHED", "confirmed")), ("hook", ("MATCHED", "confirmed")),
])
def test_burn_status(db, case, expected):
    con, cases = db
    assert conf_of(con, cases[case]) == expected


def test_fee_and_settlement(db):
    con, cases = db
    fee, minutes, cls = con.execute("SELECT fee_usdc, settle_minutes, transfer_class FROM cctp_portfolio.transfers "
                                    "WHERE burn_tx = ?", [cases["fast_ok"]]).fetchone()
    assert (fee, minutes, cls) == (0.1, 1.0, "fast")


# ---------- finding 6: overdue, not "failed" ----------
def test_no_mint_after_expiry_is_overdue_unclaimed(db):
    con, cases = db
    assert conf_of(con, cases["overdue"]) == ("OVERDUE_UNCLAIMED", "no_mint")
    assert con.execute("SELECT COUNT(*) FROM cctp_portfolio.transfers WHERE status LIKE '%FAILED%'").fetchone()[0] == 0


# ---------- finding 2: confirmed / inferred / unresolved ----------
def test_equal_duplicates_are_inferred_not_confirmed(db):
    con, cases = db
    rows = con.execute("SELECT status, match_confidence, nonce FROM cctp_portfolio.transfers WHERE burn_tx IN (?, ?) "
                       "ORDER BY burn_time", [cases["dup1"], cases["dup2"]]).fetchall()
    assert rows == [("MATCHED", "inferred", "0x" + u(104, 32)), ("MATCHED", "inferred", "0x" + u(105, 32))]


def test_unequal_duplicates_are_unresolved(db):
    con, cases = db
    assert conf_of(con, cases["short1"]) == ("UNRESOLVED", "unresolved")
    assert conf_of(con, cases["short2"]) == ("UNRESOLVED", "unresolved")
    assert con.execute("SELECT record_type, status FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                       [cases["short_mint"]]).fetchone() == ("mint_unresolved", "UNRESOLVED")


def test_identical_transfer_crossing_lookback_is_unresolved(db):
    con, cases = db
    assert conf_of(con, cases["cross"]) == ("UNRESOLVED", "unresolved")
    assert con.execute("SELECT status FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                       [cases["cross_old_mint"]]).fetchone() == ("UNRESOLVED",)


def test_out_of_order_settlement_of_different_transfers(db):
    con, cases = db
    a = con.execute("SELECT status, match_confidence, nonce FROM cctp_portfolio.transfers WHERE burn_tx = ?",
                    [cases["ooo_a"]]).fetchone()
    b = con.execute("SELECT status, match_confidence, nonce FROM cctp_portfolio.transfers WHERE burn_tx = ?",
                    [cases["ooo_b"]]).fetchone()
    assert a == ("MATCHED", "confirmed", "0x" + u(115, 32))
    assert b == ("MATCHED", "confirmed", "0x" + u(114, 32))


def test_dashboard_stats_separate_confirmed_inferred_unresolved(db):
    con, _ = db
    d = outputs(con)["daily_summary"]
    day15 = d[d["day"].astype(str) == "2026-12-15"].iloc[0]
    # 2026-12-15: overdue, mismatch, dup1+dup2 (inferred), short1+short2 (unresolved).
    assert (day15["settled_confirmed"], day15["settled_inferred"], day15["unresolved"]) == (0, 2, 2)
    assert "confirmed_rate" in d.columns and "settled_rate" not in d.columns


# ---------- finding 1: common cutoff and missing blocks ----------
def test_common_cutoff_is_earlier_chain(db):
    con, _ = db
    cutoff = con.execute("SELECT data_cutoff FROM cctp_portfolio.params").fetchone()[0]
    assert cutoff == datetime(2026, 12, 21, 10, tzinfo=timezone.utc)


def test_mint_after_common_cutoff_is_ignored(db):
    con, cases = db
    assert conf_of(con, cases["late_mint_burn"]) == ("PENDING", "no_mint")


def test_missing_arbitrum_blocks_make_unmatched_burns_data_incomplete():
    con, cases = make_db(arb_gap_day="2026-12-17")
    assert conf_of(con, cases["overdue"])[0] == "DATA_INCOMPLETE"     # burn 12-15, gap 12-17
    assert conf_of(con, cases["pending"])[0] == "PENDING"             # burn 12-20, after the gap
    assert conf_of(con, cases["fast_ok"])[0] == "MATCHED"             # matched pairs unaffected
    assert outputs(con)["run_metadata"]["arb_gap_days"].iloc[0] == 1


def test_window_past_cutoff_stops_the_run():
    with pytest.raises(Exception, match="Window not covered"):
        make_db(eth_last="2026-12-20 10:00:00+00")


# ---------- window edges ----------
def test_window_boundaries(db):
    con, cases = db
    assert con.execute("SELECT settled_after_window FROM cctp_portfolio.transfers WHERE burn_tx = ?",
                       [cases["after_window"]]).fetchone() == (True,)
    assert con.execute("SELECT record_type, status FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                       [cases["prewindow_mint"]]).fetchone() == ("mint_prewindow_burn", "MATCHED")
    assert status_of(con, cases["prewindow"]) is None


def test_other_records(db):
    con, cases = db
    assert con.execute("SELECT record_type, status FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                       [cases["orphan_mint"]]).fetchone() == ("mint_no_candidate_in_extract", "DATA_INCOMPLETE")
    assert con.execute("SELECT record_type, status FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                       [cases["v1"]]).fetchone() == ("legacy_v1_receive", "UNSUPPORTED")
    assert con.execute("SELECT record_type, status FROM cctp_portfolio.transfers WHERE burn_tx = ?",
                       [cases["non_usdc"]]).fetchone() == ("burn_unsupported", "UNSUPPORTED")


def test_burn_count(db):
    con, _ = db
    # 15 USDC burns in the window (prewindow, pre-lookback and non-USDC burns excluded)
    assert con.execute("SELECT COUNT(*) FROM cctp_portfolio.transfers WHERE record_type = 'burn'").fetchone()[0] == 15


# ---------- finding 5: exception totals vs exported ----------
def test_exception_counts_reported_and_truncation_flagged():
    con, _ = make_db()
    base = outputs(con)
    meta = base["run_metadata"].iloc[0]
    total = int(base["exceptions_summary"]["records"].sum())
    assert (meta["exceptions_total"], meta["exceptions_exported"], meta["exceptions_truncated"]) == (total, total, 0)
    assert len(base["exceptions"]) == total
    con.execute("INSERT INTO cctp_portfolio.transfers (record_type, status) "
                "SELECT 'burn_unsupported', 'UNSUPPORTED' FROM range(2100)")
    more = outputs(con)
    meta = more["run_metadata"].iloc[0]
    assert meta["exceptions_total"] == total + 2100
    assert meta["exceptions_exported"] == 2000 and meta["exceptions_truncated"] == total + 100
    assert len(more["exceptions"]) == 2000
    assert int(more["exceptions_summary"]["records"].sum()) == total + 2100


# ---------- 7-day run review: undecoded messages and unmatched mints ----------
def rec(con, col, tx):
    return con.execute(f"SELECT record_type, status, reason FROM cctp_portfolio.transfers WHERE {col} = ?",
                       [tx]).fetchone()


def test_other_sender_messages_are_unsupported_on_both_chains(db):
    con, cases = db
    for col, case in (("burn_tx", "eth_other_sender"), ("mint_tx", "arb_other_sender")):
        rt, status, reason = rec(con, col, cases[case])
        assert (rt, status) == ("non_token_message", "UNSUPPORTED")
        assert "0xec0a380c2e31894809640ecf3f6ded476a5ab7a2" in reason


def test_genuine_decoding_failures_stay_data_incomplete(db):
    con, cases = db
    assert rec(con, "burn_tx", cases["eth_tm_short_body"])[:2] == ("burn_undecoded", "DATA_INCOMPLETE")
    assert rec(con, "mint_tx", cases["arb_tm_short_body"])[:2] == ("receive_undecoded", "DATA_INCOMPLETE")
    rt, status, reason = rec(con, "burn_tx", cases["eth_truncated_header"])
    assert (rt, status) == ("burn_undecoded", "DATA_INCOMPLETE") and "header" in reason


def test_older_content_match_is_a_candidate_not_the_source(db):
    con, cases = db
    row = con.execute("SELECT record_type, status, burn_tx, burn_time, candidate_source_tx, reason "
                      "FROM cctp_portfolio.transfers WHERE mint_tx = ?", [cases["old_source_mint"]]).fetchone()
    assert row[:5] == ("mint_candidate_before_lookback", "DATA_INCOMPLETE", None, None, cases["old_source_burn"])
    assert "unverified candidate" in row[5]


def test_repeated_content_candidate_is_never_presented_as_source(db):
    # Reproduces the 7-day finding: the latest identical burn is picked, not the true source.
    con, cases = db
    burn_tx, cand = con.execute("SELECT burn_tx, candidate_source_tx FROM cctp_portfolio.transfers WHERE mint_tx = ?",
                                [cases["repeat_content_mint"]]).fetchone()
    assert burn_tx is None
    assert cand == cases["decoy_old_source"] and cand != cases["true_old_source"]


def test_in_scope_exceptions_exported_before_unsupported():
    con, _ = make_db()
    con.execute("INSERT INTO cctp_portfolio.transfers (record_type, status) "
                "SELECT 'burn_unsupported', 'UNSUPPORTED' FROM range(2100)")
    exc = outputs(con)["exceptions"]
    in_scope = con.execute("SELECT COUNT(*) FROM cctp_portfolio.transfers WHERE status != 'UNSUPPORTED' AND NOT "
                           "(status = 'MATCHED' AND record_type = 'burn' AND match_confidence = 'confirmed' "
                           "AND NOT COALESCE(settled_after_window, FALSE))").fetchone()[0]
    assert (exc["status"] != "UNSUPPORTED").sum() == in_scope
    assert list(exc["status"][:in_scope]).count("UNSUPPORTED") == 0


def test_no_reserved_word_groups_as_cte_name():
    import re
    for f in (ROOT / "sql").glob("*.sql"):
        assert not re.search(r"(?im)^\s*groups\s+AS\s*\(", f.read_text()), f.name
