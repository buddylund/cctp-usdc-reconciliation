#!/usr/bin/env python3
"""Check a sample of the SQL matches against Circle's public CCTP API.

The on-chain method pairs burns and mints by message content, because CCTP V2 nonces are
assigned off-chain. Circle's API (GET /v2/messages/{sourceDomain}?transactionHash=...) returns
the nonce Circle actually assigned to each burn, so it is an independent check of the pairing.

Usage (Python 3.9+, standard library only, no API key):
    python scripts/validate_sample.py results/<window>/validation_sample.csv

Writes validation_results.csv and validation_summary.md next to the input file.
"""
from __future__ import annotations

import argparse
import csv
import json
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from decimal import Decimal
from pathlib import Path

DEFAULT_BASE_URL = "https://iris-api.circle.com"
ETHEREUM_DOMAIN = 0
# Pairs whose nonce must match Circle's. Every row here must be AGREE for the gate to pass.
CHECKED_STRATA = ("matched_confirmed", "matched_inferred")
ARBITRUM_DOMAIN = 3


def norm_hex(value: str | None) -> str:
    """Lower-case hex without 0x, left-padded to 64 characters (bytes32)."""
    if not value:
        return ""
    v = value.strip().lower()
    if v.startswith("0x"):
        v = v[2:]
    return v.rjust(64, "0")


def _int_or_none(value) -> int | None:
    if value in (None, ""):
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def usdc_to_raw(value: str | None) -> int | None:
    if value in (None, ""):
        return None
    return int((Decimal(value) * 1_000_000).to_integral_value())


def fetch(base_url: str, params: dict, timeout: float = 20.0) -> tuple[int, dict | None]:
    url = f"{base_url}/v2/messages/{ETHEREUM_DOMAIN}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"Accept": "application/json",
                                               "User-Agent": "cctp-portfolio-validation"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.status, json.loads(resp.read().decode())
        except urllib.error.HTTPError as e:
            if e.code == 429:  # Circle blocks for 5 minutes after the rate limit is exceeded
                print("Rate limited (429). Waiting 5 minutes...", file=sys.stderr)
                time.sleep(305)
                continue
            if e.code == 404:
                return 404, None
            return e.code, None
        except (urllib.error.URLError, TimeoutError):
            time.sleep(2 * (attempt + 1))
    return 0, None


def pick_message(messages: list, amount_raw: int | None) -> dict | None:
    """Choose the Ethereum -> Arbitrum message in the transaction with the expected amount."""
    candidates = []
    for msg in messages or []:
        dm = msg.get("decodedMessage") or {}
        body = dm.get("decodedMessageBody") or {}
        if str(dm.get("destinationDomain")) != str(ARBITRUM_DOMAIN):
            continue
        if amount_raw is not None and body.get("amount") not in (None, "") \
                and int(body["amount"]) != amount_raw:
            continue
        candidates.append(msg)
    return candidates[0] if len(candidates) == 1 else None


def check_row(row: dict, base_url: str) -> dict:
    out = {"stratum": row["stratum"], "status": row["status"], "record_type": row.get("record_type", ""),
           "burn_tx": row.get("burn_tx", ""), "mint_tx": row.get("mint_tx", ""),
           "candidate_source_tx": row.get("candidate_source_tx", ""), "our_nonce": norm_hex(row.get("nonce")),
           "query": "", "api_http": "", "api_status": "", "api_nonce": "", "api_amount_raw": "",
           "api_fee_executed_raw": "", "api_delay_reason": "", "api_source_tx": "",
           "api_destination_mint_tx": "", "verdict": "", "note": ""}
    amount_raw = usdc_to_raw(row.get("amount_usdc"))

    # Mint-side rows (no burn paired by the method) are looked up by the destination nonce, which
    # is on-chain and exact. A content-based candidate source is never used as the lookup key.
    mint_side = row.get("record_type", "").startswith("mint") or not row.get("burn_tx")
    if mint_side and row.get("nonce"):
        out["query"] = "nonce"
        code, data = fetch(base_url, {"nonce": row["nonce"]})
    elif row.get("burn_tx"):
        out["query"] = "transactionHash"
        code, data = fetch(base_url, {"transactionHash": row["burn_tx"]})
    else:
        out.update(verdict="SKIPPED", note="no burn tx or nonce")
        return out
    out["api_http"] = code
    out["api_source_tx"] = ((data or {}).get("sourceTxHash") or "").lower()

    msg = pick_message((data or {}).get("messages", []), amount_raw) if data else None
    if msg is None:
        out.update(verdict="API_NO_DATA",
                   note="no single Ethereum->Arbitrum message with this amount in the API response")
        return out

    dm = msg.get("decodedMessage") or {}
    body = dm.get("decodedMessageBody") or {}
    out["api_status"] = msg.get("status", "")
    out["api_nonce"] = norm_hex(dm.get("nonce") or msg.get("eventNonce"))
    out["api_amount_raw"] = body.get("amount", "")
    out["api_fee_executed_raw"] = body.get("feeExecuted", "")
    out["api_delay_reason"] = msg.get("delayReason") or ""
    out["api_destination_mint_tx"] = (msg.get("destinationMintTxHash") or "").lower()

    if row["stratum"] in CHECKED_STRATA:
        # Every compared field must be present on both sides; a missing value never passes.
        our_fee = usdc_to_raw(row.get("fee_usdc"))
        api_amount = _int_or_none(out["api_amount_raw"])
        api_fee = _int_or_none(out["api_fee_executed_raw"])
        missing = [name for name, v in (("our nonce", out["our_nonce"]), ("API nonce", out["api_nonce"]),
                                        ("our amount", amount_raw), ("API amount", api_amount),
                                        ("our fee", our_fee), ("API fee", api_fee)) if v in (None, "")]
        if missing:
            out.update(verdict="MISSING_FIELDS", note="missing: " + ", ".join(missing))
        elif out["our_nonce"] != out["api_nonce"]:
            out.update(verdict="DISAGREE", note="API nonce differs from the nonce of the paired mint")
        elif api_amount != amount_raw:
            out.update(verdict="DISAGREE", note="amount differs")
        elif api_fee != our_fee:
            out.update(verdict="DISAGREE", note="feeExecuted differs")
        else:
            out["verdict"] = "AGREE"
    else:
        # Exceptions: record what Circle reports, for a human to read (not part of the gate).
        out["verdict"] = "INFO"
        notes = []
        if out["query"] == "nonce":
            if out["api_nonce"] != out["our_nonce"]:
                notes.append("API nonce differs from the queried nonce")
            if out["api_destination_mint_tx"]:
                same = out["api_destination_mint_tx"] == (row.get("mint_tx") or "").lower()
                notes.append("Circle destination mint " + ("matches" if same else "DIFFERS from") + " our mint")
            if row.get("candidate_source_tx"):
                same = out["api_source_tx"] == row["candidate_source_tx"].lower()
                notes.append("content-based candidate " + ("matches" if same else "is NOT") + " Circle's source")
        out["note"] = "; ".join(notes)
    return out


def evaluate_gate(results: list[dict]) -> tuple[bool, list[str]]:
    """Return (verified, reasons). Missing data never counts as verification."""
    reasons = []
    confirmed = [r for r in results if r["stratum"] == "matched_confirmed"]
    if not confirmed:
        reasons.append("no confirmed matches in the sample")
    for stratum in CHECKED_STRATA:
        rows = [r for r in results if r["stratum"] == stratum]
        bad = {v: sum(1 for r in rows if r["verdict"] != "AGREE" and r["verdict"] == v)
               for v in sorted({r["verdict"] for r in rows} - {"AGREE"})}
        for verdict, n in bad.items():
            if n:
                reasons.append(f"{stratum}: {n} row(s) {verdict}")
    return (not reasons), reasons


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("sample_csv", type=Path)
    ap.add_argument("--base-url", default=DEFAULT_BASE_URL)
    ap.add_argument("--delay", type=float, default=0.3, help="seconds between requests")
    args = ap.parse_args()

    rows = list(csv.DictReader(args.sample_csv.open(newline="", encoding="utf-8")))
    if not rows:
        print("Sample file is empty.", file=sys.stderr)
        return 1

    results = []
    for i, row in enumerate(rows, 1):
        results.append(check_row(row, args.base_url.rstrip("/")))
        print(f"[{i}/{len(rows)}] {row['stratum']}: {results[-1]['verdict']}")
        time.sleep(args.delay)

    out_dir = args.sample_csv.parent
    with (out_dir / "validation_results.csv").open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(results[0].keys()))
        w.writeheader()
        w.writerows(results)

    verified, reasons = evaluate_gate(results)
    lines = [
        "# Validation summary",
        "",
        f"Sample file: `{args.sample_csv.name}` ({len(results)} rows). API: `{args.base_url}`.",
        "",
        "| Stratum | Rows | AGREE | DISAGREE | MISSING_FIELDS | API_NO_DATA | INFO | SKIPPED |",
        "|---|---|---|---|---|---|---|---|",
    ]
    for s in sorted({r["stratum"] for r in results}):
        rs = [r for r in results if r["stratum"] == s]
        c = lambda v: sum(1 for r in rs if r["verdict"] == v)
        lines.append(f"| {s} | {len(rs)} | {c('AGREE')} | {c('DISAGREE')} | {c('API_NO_DATA')} | "
                     f"{c('INFO')} | {c('SKIPPED')} |")
    lines += [
        "",
        f"**Matching method verified on this sample: {'YES' if verified else 'NO'}**",
        "",
        "Gate rule: at least one confirmed match is sampled, and every confirmed and inferred match "
        "in the sample has an API answer whose nonce, amount and fee agree, with every field present on "
        "both sides. Missing data counts as a failure, not a pass. Unresolved and exception rows are reported for reading only.",
    ]
    if reasons:
        lines += ["", "Reasons the gate did not pass:", ""] + [f"- {r}" for r in reasons]
    lines += ["", "This is an automated cross-check against Circle's API, not an independent human audit."]
    (out_dir / "validation_summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    return 0 if verified else 2


if __name__ == "__main__":
    sys.exit(main())
