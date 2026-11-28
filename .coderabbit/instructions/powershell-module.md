---
id: powershell-module
name: PowerShell module and tooling rules
paths:
  - "SnipeitPS/**/*.ps1"
  - "SnipeitPS/**/*.psm1"
  - "mcp/**/*.ps1"
  - "Tools/**/*.psm1"
---

# PowerShell module and tooling review rules

- Enforce dual compatibility with Windows PowerShell 5.1 and PowerShell 7+. Flag PowerShell 7-only
  syntax (`?:`, `??`, `&&`, `||`) and .NET Core-only APIs without a version guard.
- Require `[CmdletBinding(SupportsShouldProcess = $true)]` and `$PSCmdlet.ShouldProcess()` on all
  mutative cmdlets (`New-*`, `Set-*`, `Remove-*`, `Reset-*`, `Restore-*`, `Sync-*`, `Invoke-*`).
- Require pipeline streaming via `process {}` blocks and `[System.Collections.Generic.List[T]]` or
  `[System.Collections.Generic.Queue[T]]` instead of `ArrayList` or array `+=` inside loops.
- Require `PSTypeName` tagging and `[OutputType()]` on public cmdlet outputs.
- Require `Route` and `PathParameter` URI escaping instead of raw URL path interpolation, and check
  that passwords, API keys, and `Authorization` headers are redacted from debug output and error
  `TargetObject` payloads.
- Require `yyyy-MM-dd` or invariant timestamp formatting for Snipe-IT date parameters.
- Flag non-help code comments (`#` comments and non-help block comments) that violate
  `.comment-ratchet.json`. PowerShell block comment-based help and `#Requires` directives are exempt.
