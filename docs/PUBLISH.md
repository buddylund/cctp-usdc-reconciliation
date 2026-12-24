# Publication checklist

Publish only after the revision 4 outputs are regenerated and you have approved publication.

## Before publishing

- [ ] `results/7d-2026-12-14_to_2026-12-21/` holds the final files: `daily_summary`,
      `status_summary`, `settlement_stats`, `fees`, `exceptions_summary`, `exceptions`,
      `validation_sample`, `validation_results` (.csv), `validation_summary.md`, `run_metadata`,
      `freshness_and_gaps`, `exception_review`, `exception_evidence_a/b/c` (.csv), and the
      `original-evidence/` folder unchanged.
- [x] No `validation_summary.csv` anywhere (`pytest` fails if there is one).
- [ ] The `RUN` constant in `index.html` matches that folder name.
- [x] `docs/VALIDATION.md` holds the revision 4 validator summary. Spot checks stay marked "not
      performed" unless you actually do them.
- [x] `docs/RUN_LOG.md` records known estimates and actual bytes; unrecorded founder time and actual byte totals are explicitly unknown.
- [ ] `python -m http.server 8000` → every dashboard panel loads at http://localhost:8000.
- [ ] `pytest -q tests` → 49 passed reported by development assistant; not independently rerun.
- [x] Nothing claims an independent human audit or manual checks that were not done.
- [ ] No keys, tokens or personal details anywhere (the project uses none).

## Publish on GitHub (manual, about 15 minutes)

1. github.com → **New repository** → name `cctp-usdc-reconciliation`, **Public**, no README,
   .gitignore or license (the project has its own) → **Create repository**.
2. **uploading an existing file** → drag in the **contents** of the unzipped
   `cctp-usdc-reconciliation` folder, including the folders. Hidden files (`.gitignore`) may not
   show in File Explorer: turn on View → Show → Hidden items. Commit message: "Initial publication".
3. **Settings → Pages → Build and deployment → Deploy from a branch → main → / (root) → Save**.
4. Wait 1–2 minutes, open `https://<your-user>.github.io/cctp-usdc-reconciliation/` and check
   every panel.
5. In `README.md` on GitHub, replace `<your-github-user>` in the dashboard link (pencil icon →
   edit → commit).
6. Add the repository and dashboard links to the Upwork portfolio entry (wording in the paid work
   kit).
