---
id: module-manifest
name: Module manifest export hygiene
paths:
  - "SnipeitPS/SnipeitPS.psd1"
---

# Module manifest review rules

- Require explicit symbol lists in `FunctionsToExport`, `AliasesToExport`, and `ScriptsToProcess`.
  Flag wildcards (`*`).
- Verify exported function names match files under `SnipeitPS/Public/` and class scripts match
  `SnipeitPS/Classes/`.
- Preserve `PowerShellVersion = '5.1'` and `CompatiblePSEditions = @('Desktop', 'Core')`.
- Flag non-help code comments and commented-out manifest template keys.
