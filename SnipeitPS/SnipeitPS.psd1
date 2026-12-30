@{

RootModule = 'SnipeitPS'

ModuleVersion = '2.0.4'

CompatiblePSEditions = @('Desktop', 'Core')

GUID = 'f86f4db4-1cb1-45c4-b7bf-6762531bfdeb'

Author = 'Stephen Maunder, Jay Cap'

CompanyName = 'Unknown'

Copyright = '(c) 2017 Stephen Maunder, (c) 2026 Jay Cap. All rights reserved.'

Description = 'PowerShell API for Snipe-IT Asset Management'

PowerShellVersion = '5.1'

ScriptsToProcess = @(
    'Classes/SnipeitCache.ps1',
    'Classes/SnipeitSession.ps1',
    'Classes/SnipeitCompleters.ps1'
)

FormatsToProcess = @('SnipeitPS.format.ps1xml')

FunctionsToExport = @(
        'Get-SnipeitCheckoutRequest',
        'Get-SnipeitRequestableItem',
        'Get-SnipeitDashboardActivity',
        'Get-SnipeitDashboardSummary',
        'Get-SnipeitCalendarEvent',
        'Get-SnipeitLowStockItem',
        'Get-SnipeitModelAsset',
        'Get-SnipeitUserConsumable',
        'Restore-SnipeitModel',
        'Restore-SnipeitAccessory',
        'Restore-SnipeitComponent',
        'Restore-SnipeitConsumable',
        'Revoke-SnipeitCurrentToken',
        'New-SnipeitMaintenanceType',
        'Set-SnipeitMaintenanceType',
        'Remove-SnipeitMaintenanceType',
        'Complete-SnipeitAssetMaintenance',
        'Get-SnipeitAssetMaintenanceNote',
        'New-SnipeitAssetMaintenanceNote',
        'Get-SnipeitMaintenanceType',
        'Set-SnipeitLicenseOwner',
        'Reset-SnipeitLicenseOwner',

        'Add-SnipeitKitItem',
        'Clear-SnipeitBarcode',
        'Clear-SnipeitCache',
        'Connect-SnipeitPS',
        'Get-SnipeitAccountEula',
        'Get-SnipeitAccountRequest',
        'Get-SnipeitAccessory',
        'Get-SnipeitAccessoryOwner',
        'Get-SnipeitActivity',
        'Get-SnipeitActivityChart',
        'Get-SnipeitAsset',
        'Get-SnipeitAssetAssignment',
        'Get-SnipeitAssetDue',
        'Get-SnipeitAssetFile',
        'Get-SnipeitAssetLicense',
        'Get-SnipeitAssetMaintenance',
        'Get-SnipeitAssetNote',
        'Get-SnipeitAuditDue',
        'Get-SnipeitAuditOverdue',
        'Get-SnipeitBackup',
        'Get-SnipeitCategory',
        'Get-SnipeitCompany',
        'Get-SnipeitComponent',
        'Get-SnipeitComponentAsset',
        'Get-SnipeitConsumable',
        'Get-SnipeitConsumableUser',
        'Get-SnipeitCurrentUser',
        'Get-SnipeitCustomField',
        'Get-SnipeitDepartment',
        'Get-SnipeitDepreciation',
        'Get-SnipeitDepreciationReport',
        'Get-SnipeitFieldset',
        'Get-SnipeitFieldsetField',
        'Get-SnipeitFile',
        'Get-SnipeitGroup',
        'Get-SnipeitHistory',
        'Get-SnipeitImport',
        'Get-SnipeitKit',
        'Get-SnipeitKitItem',
        'Get-SnipeitLabelDefinition',
        'Get-SnipeitLicense',
        'Get-SnipeitLicenseSeat',
        'Get-SnipeitLocation',
        'Get-SnipeitLocationAsset',
        'Get-SnipeitLocationAssignment',
        'Get-SnipeitLoginAttempt',
        'Get-SnipeitManufacturer',
        'Get-SnipeitModel',
        'Get-SnipeitModelFile',
        'Get-SnipeitOrderItem',
        'Get-SnipeitPersonalAccessToken',
        'Get-SnipeitRequestableAsset',
        'Get-SnipeitSetting',
        'Get-SnipeitSelectList',
        'Get-SnipeitStatus',
        'Get-SnipeitStatusAsset',
        'Get-SnipeitStatusCount',
        'Get-SnipeitSupplier',
        'Get-SnipeitUser',
        'Get-SnipeitUserAccessory',
        'Get-SnipeitUserAsset',
        'Get-SnipeitUserEula',
        'Get-SnipeitUserLicense',
        'Get-SnipeitVersion',
        'Invoke-SnipeitImport',
        'Invoke-SnipeitQuantityAdjustment',
        'New-SnipeitAccessory',
        'New-SnipeitAccountRequest',
        'New-SnipeitAsset',
        'New-SnipeitAssetFile',
        'New-SnipeitAssetLabel',
        'New-SnipeitAssetMaintenance',
        'New-SnipeitAssetNote',
        'New-SnipeitAudit',
        'New-SnipeitCategory',
        'New-SnipeitCompany',
        'New-SnipeitComponent',
        'New-SnipeitConsumable',
        'New-SnipeitCustomField',
        'New-SnipeitDepartment',
        'New-SnipeitDepreciation',
        'New-SnipeitFieldset',
        'New-SnipeitFile',
        'New-SnipeitGroup',
        'New-SnipeitImport',
        'New-SnipeitKit',
        'New-SnipeitLicense',
        'New-SnipeitLocation',
        'New-SnipeitManufacturer',
        'New-SnipeitModel',
        'New-SnipeitModelFile',
        'New-SnipeitPersonalAccessToken',
        'New-SnipeitStatus',
        'New-SnipeitSupplier',
        'New-SnipeitUser',
        'Register-SnipeitCustomField',
        'Remove-SnipeitAccessory',
        'Remove-SnipeitAccountRequest',
        'Remove-SnipeitAsset',
        'Remove-SnipeitAssetFile',
        'Remove-SnipeitAssetMaintenance',
        'Remove-SnipeitCategory',
        'Remove-SnipeitCompany',
        'Remove-SnipeitComponent',
        'Remove-SnipeitConsumable',
        'Remove-SnipeitCustomField',
        'Remove-SnipeitDepartment',
        'Remove-SnipeitDepreciation',
        'Remove-SnipeitFieldset',
        'Remove-SnipeitFile',
        'Remove-SnipeitGroup',
        'Remove-SnipeitImport',
        'Remove-SnipeitKit',
        'Remove-SnipeitKitItem',
        'Remove-SnipeitLicense',
        'Remove-SnipeitLocation',
        'Remove-SnipeitManufacturer',
        'Remove-SnipeitModel',
        'Remove-SnipeitModelFile',
        'Remove-SnipeitPersonalAccessToken',
        'Remove-SnipeitStatus',
        'Remove-SnipeitSupplier',
        'Remove-SnipeitUser',
        'Reset-SnipeitAccessoryOwner',
        'Reset-SnipeitAssetOwner',
        'Reset-SnipeitComponentOwner',
        'Restore-SnipeitAsset',
        'Restore-SnipeitManufacturer',
        'Restore-SnipeitUser',
        'Save-SnipeitBackup',
        'Save-SnipeitFile',
        'Send-SnipeitTestMail',
        'Send-SnipeitUserInventory',
        'Set-SnipeitAccessory',
        'Set-SnipeitAccessoryOwner',
        'Set-SnipeitAsset',
        'Set-SnipeitAssetMaintenance',
        'Set-SnipeitAssetOwner',
        'Set-SnipeitCategory',
        'Set-SnipeitCompany',
        'Set-SnipeitComponent',
        'Set-SnipeitComponentOwner',
        'Set-SnipeitConsumable',
        'Set-SnipeitConsumableOwner',
        'Set-SnipeitCustomField',
        'Set-SnipeitDepartment',
        'Set-SnipeitDepreciation',
        'Set-SnipeitFieldset',
        'Set-SnipeitFieldsetOrder',
        'Set-SnipeitGroup',
        'Set-SnipeitInfo',
        'Set-SnipeitKit',
        'Set-SnipeitKitItem',
        'Set-SnipeitLicense',
        'Set-SnipeitLicenseSeat',
        'Set-SnipeitLocation',
        'Set-SnipeitManufacturer',
        'Set-SnipeitModel',
        'Set-SnipeitStatus',
        'Set-SnipeitSupplier',
        'Set-SnipeitUser',
        'Remove-SnipeitAssetBulk',
        'Set-SnipeitAssetCheckoutBulk',
        'Sync-SnipeitAsset',
        'Sync-SnipeitLdapUser',
        'Test-SnipeitLdap',
        'Test-SnipeitLdapCredential',
        'Test-SnipeitStatusDeployable',
        'Unregister-SnipeitCustomField',
        'Update-SnipeitAlias',
        'Update-SnipeitAssetAudit',
        'Update-SnipeitAssetBulk'
)

CmdletsToExport = @()

VariablesToExport = @()

AliasesToExport = @(
    'Get-Asset',
    'Get-AssetMaintenance',
    'Get-Category',
    'Get-Company',
    'Get-Component',
    'Get-CustomField',
    'Get-Department',
    'Get-Fieldset',
    'Get-Manufacturer',
    'Get-Model',
    'Get-Status',
    'Get-Supplier',
    'Get-User',
    'New-Asset',
    'New-AssetMaintenance',
    'New-Category',
    'New-Component',
    'New-CustomField',
    'New-Department',
    'New-License',
    'Set-License',
    'Get-License',
    'New-Location',
    'New-Manufacturer',
    'New-Model',
    'New-User',
    'Set-Asset',
    'Set-AssetOwner',
    'Set-Component',
    'Set-Model',
    'Set-Info',
    'Set-User',
    'New-Accessory',
    'Set-Accessory',
    'Get-Accessory',
    'Remove-Asset',
    'Remove-User'
)


PrivateData = @{

    PSData = @{

        Tags = @('SnipeIT', 'Snipe-IT', 'AssetManagement', 'ITAM', 'Inventory', 'API', 'REST')

        LicenseUri = 'https://github.com/mrjcap/SnipeitPS/blob/master/LICENSE'

        ProjectUri = 'https://github.com/mrjcap/SnipeitPS'

        ReleaseNotes = @'
Version 2.0.4 (2026-12-30):
- Add lazy C# hot-path accelerator (Get-SnipeitFastRuntime) plus SHA-256, base-URL, and completer caching (#57).
- Add formal verification suite under spec/ (5 TLA+ models with WF_vars liveness, 11 guards, 3 replays, strict drift gate), E2E HTTPS/MCP harness, and Docker contract parity (#60, #71).
- Add Windows PowerShell 5.1 (.NET 4.8) CI smoke test and live HTTPS Snipe-IT Docker integration suite (141/141 passing on v8.8.7) (#72).
- Harden single-lock session pinning across pagination, fieldsets, multi-step cmdlets, and multipart uploads (#59, #65, #68, #69).
- Harden MCP JSON-RPC protocol (-32700/-32600, silent notifications, allowlist-first, required args, id=0), base-URL percent idempotence, parameter default cloning, and Save-SnipeitBackup -Latest fail-stop (#62, #63, #64, #67, #70).
- Harden Constant-mode ceiling rounding, Adaptive throttle, cache/completer isolation, and teardown guards (#56, #66).
- Remove 5 unused legacy-override wrappers, extract shared HTTP/URI/error/throttle helpers, stream 81 public cmdlets, wire hardened Test-SnipeitAlias across all 37 aliased cmdlets, validate file ID ranges, pin pipeline sessions in begin, and fix falsy-0 asset_ids guard (#73, #74, #75).
- Eliminate redundant Pester BeforeDiscovery Import-Module -Force reloads across 122 test files (#75).
- Validate source with 2678 offline tests on PowerShell 7 for Windows, Windows PowerShell 5.1 CI smoke test, and 141/141 live HTTPS Docker integration tests against Snipe-IT v8.8.7; PowerShell Gallery is unchanged.

Version 2.0.3 (2026-12-16):
- Add per-thread tenant-isolated WebSession keep-alive pooling with in-place cookie expiry.
- Add pre-flight API guards (gated on SNIPEITPS_SKIP_PREFLIGHT) for inventory, company_id, assets, licenses, and maintenance.
- Harden Connect-SnipeitPS probe isolation, session pinning, legacy overrides, origin guards, and shared download throttling.
- Harden SnipeitCache concurrency fencing, FIFO eviction, and fail-closed tenant-scoped tab completion.
- Harden dispatcher pagination, SnipeitParseError propagation, multipart header sanitization, and PS 5.1 upload parity.
- Harden Sync-SnipeitAsset drift/check-in ordering, Set-SnipeitAsset 100-ID bulk chunking, Get-SnipeitAsset pipeline routing, and headless MCP writes.
- Optimize module import, Get-ParameterValue default caching, Measure-NoCodeComment token scanning, and streaming pagination (default limit 500 for -all).
- Validate source and extracted package with 2644 offline tests on PowerShell 7.7.1 for Windows; PowerShell Gallery is unchanged.

Version 2.0.2 (2026-10-24):
- Add three inventory restore commands with explicit Unarchive support, for 194 exported functions.
- Add archived create/update fields and archive/deletion collection filters; extend consumable filters.
- Use accessory inventory IDs for restore pipelines and reject invalid assignment identities before HTTP.
- Validate the extracted package with 2311 offline tests on PowerShell 7.6.8 for Windows.
- Other engines, platforms, and live-server behavior were not retested. Full API parity remains incomplete.
- GitHub assets include the module package and SHA256. PowerShell Gallery is unchanged.

Version 2.0.1 (2026-10-03):
- Add 12 commands for current resource endpoints, order items, and quantity adjustments.
- Complete acquisition fields, requestable flags, default purchase costs, and collection filters.
- Preserve existing IDs and meanings by default; add explicit ID fields and opt-in NormalizeIdentity.
- Preserve maintenance colors, import blank-field options, and actual HTTP error status codes.
- Fix PowerShell 5.1 fixture loading, URI mock capture, compact JSON, and noninteractive test runners.
- Keep stock-server defects and OAuth, SCIM, and diagnostic exclusions explicit in parity scope.
- GitHub release includes the module package and SHA256; this release does not publish to PowerShell Gallery.

Compatibility notes from 2.0.0:
- Breaking changes relative to v1.15.2 require migration; see README.md and CHANGELOG.md.
- Use Connect-SnipeitPS or -Session instead of removed per-command url/apiKey parameters.
- Restored legacy alias exports and SNIPEITPS_DISABLE_LEGACY_ALIASES opt-out; prefer full Snipeit command names.
- Connections require HTTPS; HTTP credential transport is not supported.
- Maintenance assigned_to is rejected; use responsible_party_id or paired checkout snapshot fields on updates.
- New custom regex fields require a complete Laravel regex rule; custom regex updates are unsupported.
- API field coverage remains incomplete. Blocked routes and protocol exclusions are recorded in the contract ledger.

Features carried forward from 1.16.0:
- Tab completion for models, statuses, categories, locations, companies, suppliers, departments, and users.
- Cache management with Clear-SnipeitCache.
- Default table views in SnipeitPS.format.ps1xml for PSTypeName entities.
- Bulk cmdlets: Update-SnipeitAssetBulk, Remove-SnipeitAssetBulk, Set-SnipeitAssetCheckoutBulk.
- Desired state sync: Sync-SnipeitAsset (Ensure = Present|Absent).
- Multi-tenant sessions via [SnipeitSession] and -Session parameter.
- Stdio Model Context Protocol (MCP) server in mcp/SnipeitMcpServer.ps1.
- PlatyPS doc build script and compiled en-US MAML XML help.
- O(1) Queue[long] rate limiter replacing array copy sliding window.
'@

    }

}

}
