#!/usr/bin/env python3
"""
Antigravity PreToolUse hook for SnipeitPS.

Reads strict camelCase protojson from stdin and emits camelCase protojson on stdout:
  - {}                                   -> allow
  - {"decision": "deny", "reason": ...}  -> hard block (exit 0 required!)
  - {"decision": "ask", "reason": ...}   -> prompt human confirmation

Fast-paths in <20ms unless CommandLine executes git commit, git push, or gh pr create.
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

SHIP_RE = re.compile(r"\b(?:git\s+(?:commit|push)|gh\s+pr\s+create)\b")
PUSH_OR_PR_RE = re.compile(r"\b(?:git\s+push|gh\s+pr\s+create)\b")
PS_EXTS = (".ps1", ".psm1", ".psd1")
SCOPED_ROOTS = ("SnipeitPS/", "Tests/", "mcp/", "Tools/")


def emit(payload: dict) -> int:
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()
    return 0


def is_ps_ratchet_path(rel_path: str) -> bool:
    norm = rel_path.replace("\\", "/")
    if not norm.lower().endswith(PS_EXTS):
        return False
    if "/" not in norm:
        return True
    return norm.startswith(SCOPED_ROOTS)


def git_out(repo_root: Path, args: list[str]) -> str:
    res = subprocess.run(
        ["git", "-C", str(repo_root), *args],
        capture_output=True,
        text=True,
        timeout=8,
    )
    return res.stdout if res.returncode == 0 else ""


def check_comments(repo_root: Path, ps_files: list[str]) -> str | None:
    existing = [str(repo_root / f) for f in ps_files if (repo_root / f).is_file()]
    if not existing:
        return None
    rule_path = repo_root / "Tools" / "PSScriptAnalyzerRules" / "SnipeitPS.CommentRules.psm1"
    if not rule_path.is_file():
        return None

    ps_script = (
        "$ErrorActionPreference = 'Stop'; "
        "$files = $env:SNIPEIT_HOOK_FILES -split \"`n\" | Where-Object { $_ }; "
        "$hits = @(); "
        "foreach ($f in $files) { "
        "  $r = @(Invoke-ScriptAnalyzer -Path $f -CustomRulePath $env:SNIPEIT_HOOK_RULE -IncludeRule Measure-NoCodeComment); "
        "  foreach ($v in $r) { $hits += \"$($v.ScriptName):$($v.Line) $($v.Message)\" } "
        "}; "
        "if ($hits.Count -gt 0) { $hits -join '; '; exit 3 }"
    )
    env = os.environ.copy()
    env["SNIPEIT_HOOK_FILES"] = "\n".join(existing)
    env["SNIPEIT_HOOK_RULE"] = str(rule_path)
    try:
        res = subprocess.run(
            ["pwsh", "-NoProfile", "-NonInteractive", "-Command", ps_script],
            capture_output=True,
            text=True,
            env=env,
            timeout=18,
        )
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return None
    if res.returncode == 3:
        detail = res.stdout.strip() or res.stderr.strip()
        return f"Measure-NoCodeComment violation in staged PowerShell file(s): {detail}"
    return None


def check_maml_xml(repo_root: Path, cmdline: str, staged: set[str]) -> str | None:
    rel = "SnipeitPS/en-US/SnipeitPS-help.xml"
    if rel not in staged:
        return None
    xml_path = repo_root / rel
    if not xml_path.is_file():
        return None
    raw = xml_path.read_bytes()
    if not raw.startswith(b"\xef\xbb\xbf"):
        return f"{rel} is missing its UTF-8 BOM. Run ./build-docs.ps1 to normalize BOM + CRLF."
    body = raw[3:]
    if b"\n" in body.replace(b"\r\n", b""):
        return f"{rel} contains bare LF line endings (expected CRLF). Run ./build-docs.ps1 to normalize."
    if "[allow-large-maml]" not in cmdline:
        numstat = git_out(repo_root, ["diff", "--cached", "--numstat", "--", rel]).strip()
        if numstat:
            parts = numstat.split("\t")
            if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
                churn = int(parts[0]) + int(parts[1])
                if churn > 500:
                    return (
                        f"{rel} has {churn} changed lines (>500 guard). Check for accidental LF/CRLF churn "
                        "or include [allow-large-maml] in the command/commit message if intentional."
                    )
    return None


def main() -> int:
    try:
        payload = json.load(sys.stdin)
    except Exception:
        return emit({})

    tool_call = payload.get("toolCall") or {}
    args = tool_call.get("args") or {}
    cmdline = str(args.get("CommandLine") or args.get("commandLine") or "")
    if not SHIP_RE.search(cmdline):
        return emit({})

    repo_root = Path(__file__).resolve().parents[2]
    agent_cwd = str(args.get("Cwd") or payload.get("cwd") or "")
    if agent_cwd:
        try:
            cwd_path = Path(agent_cwd).resolve()
            if cwd_path != repo_root and repo_root not in cwd_path.parents:
                return emit({})
        except Exception:
            pass

    is_push_or_pr = bool(PUSH_OR_PR_RE.search(cmdline))
    staged = set(ln.strip() for ln in git_out(repo_root, ["diff", "--cached", "--name-only"]).splitlines() if ln.strip())

    # 1. Zero-comment ratchet check on staged PowerShell files (plus unpushed commits on push/PR)
    ps_candidates = set(f for f in staged if is_ps_ratchet_path(f))
    if is_push_or_pr:
        upstream_diff = git_out(repo_root, ["diff", "--name-only", "origin/master..HEAD"]).splitlines()
        ps_candidates.update(f.strip() for f in upstream_diff if is_ps_ratchet_path(f.strip()))
    comment_err = check_comments(repo_root, sorted(ps_candidates))
    if comment_err:
        return emit({"decision": "deny", "reason": comment_err})

    # 2. MAML XML UTF-8 BOM + CRLF + diff-size guard
    maml_err = check_maml_xml(repo_root, cmdline, staged)
    if maml_err:
        return emit({"decision": "deny", "reason": maml_err})

    # 3. Formal verification drift check (hard deny on push/PR; ask on commit unless SYNC_COMMIT is staged)
    checker = repo_root / "spec" / "check-formal-verification"
    if checker.is_file():
        drift = subprocess.run(
            [str(checker), "--drift", "--strict"],
            cwd=str(repo_root),
            capture_output=True,
            text=True,
            timeout=8,
        )
        if drift.returncode != 0:
            if is_push_or_pr:
                return emit({
                    "decision": "deny",
                    "reason": (
                        "Blocked push/PR: formally covered files drifted from SYNC_COMMIT. "
                        "Run ./spec/check-formal-verification --all, verify TLA+ conformance, and advance SYNC_COMMIT first."
                    ),
                })
            if "spec/check-formal-verification" not in staged:
                return emit({
                    "decision": "ask",
                    "reason": (
                        "Formally covered file(s) changed relative to SYNC_COMMIT. "
                        "Proceed with this commit only if you will follow with `./spec/check-formal-verification --all` "
                        "and a `SYNC_COMMIT` sync commit before pushing."
                    ),
                })

    # 4. Warn if files under .agents/skills or .agents/rules are silently gitignored
    ignored = [
        ln.strip()
        for ln in git_out(
            repo_root,
            ["ls-files", "--others", "--ignored", "--exclude-standard", "--", ".agents/skills", ".agents/rules"],
        ).splitlines()
        if ln.strip()
    ]
    if ignored:
        sample = ", ".join(ignored[:4])
        return emit({
            "decision": "ask",
            "reason": (
                f"Untracked files under .agents/ are silently hidden by .gitignore ({sample}). "
                "Add explicit `!` allowlist lines in .gitignore if they should be committed, or confirm to continue."
            ),
        })

    return emit({})


if __name__ == "__main__":
    sys.exit(main())
