"""Unit tests for scripts/validate_sample.py with the API call replaced (no network)."""
import importlib.util
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "validate_sample", Path(__file__).resolve().parents[1] / "scripts" / "validate_sample.py")
vs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vs)

NONCE = "0x" + "ab" * 32


def api_reply(nonce=NONCE, amount="1000000", fee="100", dest="3"):
    return 200, {"messages": [{"status": "complete", "eventNonce": nonce, "delayReason": None,
                               "decodedMessage": {"destinationDomain": dest, "nonce": nonce,
                                                  "decodedMessageBody": {"amount": amount, "feeExecuted": fee}}}]}


def row(**kw):
    base = {"stratum": "matched_confirmed", "status": "MATCHED", "burn_tx": "0x1", "mint_tx": "0x2",
            "nonce": NONCE, "amount_usdc": "1.0", "fee_usdc": "0.0001"}
    base.update(kw)
    return base


def test_agree(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply())
    assert vs.check_row(row(), "x")["verdict"] == "AGREE"


def test_nonce_disagree(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(nonce="0x" + "cd" * 32))
    assert vs.check_row(row(), "x")["verdict"] == "DISAGREE"


def test_fee_disagree(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(fee="999"))
    assert vs.check_row(row(), "x")["verdict"] == "DISAGREE"


def test_other_destination_is_no_data(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(dest="6"))
    assert vs.check_row(row(), "x")["verdict"] == "API_NO_DATA"


def test_exception_is_info(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply())
    r = vs.check_row(row(stratum="exception_pending", status="PENDING", nonce=""), "x")
    assert r["verdict"] == "INFO" and r["api_status"] == "complete"


# ---------- finding 3: the gate never passes on missing data ----------
def res(stratum, verdict):
    return {"stratum": stratum, "verdict": verdict}


def test_gate_passes_only_when_all_checked_rows_agree():
    ok, reasons = vs.evaluate_gate([res("matched_confirmed", "AGREE"), res("matched_inferred", "AGREE"),
                                    res("unresolved", "INFO"), res("exception_pending", "API_NO_DATA")])
    assert ok and reasons == []


def test_gate_fails_on_missing_api_data_for_confirmed():
    ok, reasons = vs.evaluate_gate([res("matched_confirmed", "AGREE"), res("matched_confirmed", "API_NO_DATA")])
    assert not ok and any("API_NO_DATA" in r for r in reasons)


def test_gate_fails_on_inferred_disagreement_or_missing_data():
    assert not vs.evaluate_gate([res("matched_confirmed", "AGREE"), res("matched_inferred", "DISAGREE")])[0]
    assert not vs.evaluate_gate([res("matched_confirmed", "AGREE"), res("matched_inferred", "API_NO_DATA")])[0]


def test_gate_fails_without_confirmed_rows():
    ok, reasons = vs.evaluate_gate([res("matched_inferred", "AGREE")])
    assert not ok and "no confirmed matches in the sample" in reasons


def test_duplicate_transfers_in_one_tx_are_not_guessed(monkeypatch):
    # Two identical Ethereum->Arbitrum messages in one transaction: no single answer -> API_NO_DATA
    two = {"messages": api_reply()[1]["messages"] * 2}
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: (200, two))
    assert vs.check_row(row(), "x")["verdict"] == "API_NO_DATA"


# ---------- validator: missing amount or fee never passes ----------
def test_missing_api_amount_fails(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(amount=None))
    r = vs.check_row(row(), "x")
    assert r["verdict"] == "MISSING_FIELDS" and not vs.evaluate_gate([r])[0]


def test_missing_api_fee_fails(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(fee=None))
    r = vs.check_row(row(), "x")
    assert r["verdict"] == "MISSING_FIELDS" and not vs.evaluate_gate([r])[0]


def test_missing_sample_fee_fails(monkeypatch):
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply())
    r = vs.check_row(row(fee_usdc=""), "x")
    assert r["verdict"] == "MISSING_FIELDS" and "our fee" in r["note"]


def test_amount_mismatch_disagrees(monkeypatch):
    # The sample amount is used to pick the message; a single message with another amount is not picked.
    monkeypatch.setattr(vs, "fetch", lambda *a, **k: api_reply(amount="999"))
    assert vs.check_row(row(), "x")["verdict"] in ("DISAGREE", "API_NO_DATA")
    assert not vs.evaluate_gate([vs.check_row(row(), "x")])[0]


# ---------- exception mints: verified by destination nonce, never by a candidate source ----------
def test_mint_exception_queried_by_nonce_and_candidate_compared(monkeypatch):
    calls = []

    def fake(base, params, **k):
        calls.append(params)
        code, data = api_reply(amount="500000", fee="0")
        data["sourceTxHash"] = "0x7267aa"
        data["messages"][0]["destinationMintTxHash"] = "0x48a1bb"
        return code, data
    monkeypatch.setattr(vs, "fetch", fake)
    r = vs.check_row(row(stratum="exception_data_incomplete", status="DATA_INCOMPLETE",
                         record_type="mint_candidate_before_lookback", burn_tx="0xb797cc",
                         mint_tx="0x48a1bb", candidate_source_tx="0xb797cc", amount_usdc="0.5", fee_usdc="0"), "x")
    assert calls == [{"nonce": NONCE}]                       # never the guessed burn tx
    assert r["verdict"] == "INFO" and r["api_source_tx"] == "0x7267aa"
    assert "candidate is NOT Circle's source" in r["note"] and "destination mint matches" in r["note"]


def test_burn_rows_still_queried_by_transaction(monkeypatch):
    calls = []
    monkeypatch.setattr(vs, "fetch", lambda b, p, **k: (calls.append(p), api_reply())[1])
    vs.check_row(row(), "x")
    assert calls == [{"transactionHash": "0x1"}]
