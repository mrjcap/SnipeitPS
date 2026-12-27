---
name: triage-contract-parity
description: >-
  Triages failures from Tools/Verification/verify-contract-parity.py --docker
  against a real Snipe-IT container using a strict 3-way attribution protocol
  (upstream Snipe-IT API drift vs. local snipeit-verify test-double drift vs.
  Docker bootstrap failure). Use when the weekly or PR contract-parity CI job
  fails or parity_passed is false.
---

# Triage Snipe-IT Real-Container Contract Parity Failures

Use this skill **only** when `Tools/Verification/verify-contract-parity.py --docker` fails or the `snipeit-contract-parity` CI artifact reports `"parity_passed": false`. Never run this skill proactively on green runs.

## Step 1: Obtain the Parity Evidence (Zero Guessing)

- From GitHub Actions:
  ```bash
  RUN_ID="$(gh run list --workflow=verification.yml --limit 10 --json databaseId,conclusion,event -q '[.[] | select(.conclusion=="failure")][0].databaseId')"
  gh run download "$RUN_ID" -n snipeit-contract-parity -D /tmp/snipeit-parity-triage
  ```
- Or inspect the local `--evidence-out` JSON report directly.
- If `parity_passed` is `true` (or the failure was in a different CI job), stop immediately and report clean.

## Step 2: 3-Way Root-Cause Attribution

Inspect `real_version` and every entry in `comparisons` where `parity_ok == false`:

| Classification | Signals | Allowed Action |
| :--- | :--- | :--- |
| **A. Upstream Snipe-IT API Drift** | Real Snipe-IT changed HTTP status, response envelope, field name, or route semantics in a newer `real_version` AND `SnipeitPS/Public/*.ps1` assumes the old contract | **Read-only on product code.** Open or update a labeled GitHub Issue (`upstream-api-drift`) citing `real_version`, exact `double` vs. `real` JSON diff, and every affected `SnipeitPS/Public/*.ps1` cmdlet. **Never auto-mutate `SnipeitPS/` cmdlets.** |
| **B. Local Test-Double Drift (`snipeit-verify`)** | Real Snipe-IT matches Snipe-IT's documented/historical v1 contract (e.g., `401 {"error":"Unauthorized."}`), while `.agents/skills/verify-snipeitps/scripts/snipeit-verify` diverged | On a fresh branch (`fix/parity-double-<probe>`), edit **only** `.agents/skills/verify-snipeitps/scripts/snipeit-verify` (and probe assertion in `Tools/Verification/verify-contract-parity.py` if tightened). Re-verify and open a **Draft PR**. |
| **C. Container / Laravel Bootstrap Break** | Failure occurred before probes ran (MariaDB/HTTP timeout, Passport key permissions, Eloquent `Setting` schema change in `BOOTSTRAP_PHP`) | On a fresh branch (`fix/parity-bootstrap-<date>`), edit **only** `Tools/Verification/verify-contract-parity.py`. **Cap Docker re-runs at a maximum of 2 attempts** — if still broken, file an Issue with container logs and stop. |

## Step 3: Mandatory Verification Exit Gate (Before Opening Draft PR)

1. Run `./Tools/Verification/verify-contract-parity.py --docker` and prove `"parity_passed": true` (`13/13`+) with zero leftover `snipeit-parity-*` containers or networks (`docker ps -a`, `docker network ls`).
2. Run `./Tools/Verification/run-verify-snipeitps.sh` and prove **5 / 5** live HTTPS features pass with exact-PID cleanup.
3. Run `./run-tests.ps1 -Path ./Tests/SnipeitPS.Tests.ps1` (if any `.ps1` file was touched) and ensure non-root execution (never run Pester as `root` in containers).
4. Never push directly to `master` and never auto-merge.
