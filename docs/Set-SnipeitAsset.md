---
external help file: SnipeitPS-help.xml
Module Name: SnipeitPS
online version:
schema: 2.0.0
---

# Set-SnipeitAsset

## SYNOPSIS

Update a specific Asset or bulk update multiple Assets in the Snipe-IT asset system

## SYNTAX

```
Set-SnipeitAsset [-id] <Int32[]> [[-asset_tag] <String>] [[-name] <String>] [[-status_id] <Int32>]
 [[-model_id] <Int32>] [[-last_checkout] <DateTime>] [[-assigned_to] <Int32>] [[-company_id] <Int32>]
 [[-serial] <String>] [[-order_number] <String>] [[-warranty_months] <Int32>] [[-purchase_cost] <String>]
 [[-purchase_date] <DateTime>] [[-supplier_id] <Int32>] [[-requestable] <Boolean>] [[-archived] <Boolean>]
 [[-rtd_location_id] <Int32>] [[-notes] <String>] [[-RequestType] <String>] [[-image] <String>] [-image_delete]
 [[-url] <String>] [[-apiKey] <String>] [[-customfields] <Hashtable>] [[-Session] <SnipeitSession>]
 [[-location_id] <Int32>] [[-byod] <Boolean>] [[-eol_explicit] <Boolean>] [[-asset_eol_date] <DateTime>]
 [[-expected_checkin] <DateTime>] [[-next_audit_date] <DateTime>] [[-last_audit_date] <DateTime>]
 [[-last_checkin] <DateTime>] [[-assigned_user] <Int32>] [[-assigned_asset] <Int32>]
 [[-assigned_location] <Int32>] [-SkipPreFlight] [-ProgressAction <ActionPreference>] [-WhatIf] [-Confirm]
 [<CommonParameters>]
```

## DESCRIPTION

Update a specific Asset in the Snipe-IT asset system

## EXAMPLES

### EXAMPLE 1

```powershell
Set-SnipeitAsset -id 1 -status_id 1 -model_id 1 -name "Machine1"
```

### EXAMPLE 2

```powershell
Set-SnipeitAsset -id 1 -name "Machine1" -customfields @{ "_snipeit_os_5" = "Windows 10 Pro" ; "_snipeit_os_version" = `
  "1909" }
```

### EXAMPLE 3

```powershell
Get-SnipeitAsset -serial 12345678 | Set-SnipeitAsset -notes 'Just updated'
```

### EXAMPLE 4

```powershell
Set-SnipeitAsset -id 42, 43, 44 -notes "Moved to warehouse B" -rtd_location_id 5
```

## PARAMETERS

### -id

ID of the Asset or array of IDs

```yaml
Type: Int32[]
Parameter Sets: (All)
Aliases:

Required: True
Position: 1
Default value: None
Accept pipeline input: True (ByPropertyName)
Accept wildcard characters: False
```

### -asset_tag

New tag for asset.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 2
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -name

Asset name

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 3
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -status_id

Status ID of the asset, this can be obtained using Get-SnipeitStatus

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 4
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -model_id

Model ID of the asset, this can be obtained using Get-SnipeitModel

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 5
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -last_checkout

Date the asset was last checked out

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 6
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -assigned_to

Unsupported by the update endpoint. Use Set-SnipeitAssetOwner or Reset-SnipeitAssetOwner instead.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 7
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -company_id

The ID of an associated company ID

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 8
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -serial

Serial number of the asset

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 9
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -order_number

Order number for the asset

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 10
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -warranty_months

Number of months for the asset warranty

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 11
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -purchase_cost

Purchase cost of the asset, without a currency symbol

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 12
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -purchase_date

Date of asset purchase

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 13
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -supplier_id

Supplier ID of the Asset

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 14
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -requestable

Whether or not the asset can be requested by users with the permission to request assets

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: 15
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -archived

Unsupported by the update endpoint. Use status_id to select an archived or non-archived status label.

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: 16
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -rtd_location_id

The ID that corresponds to the location where the asset is usually located when not checked out

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 17
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -notes

Notes about asset

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 18
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -RequestType

HTTP request type to send to Snipe-IT system. Defaults to Patch. You could use Put if needed.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 19
Default value: Patch
Accept pipeline input: False
Accept wildcard characters: False
```

### -image

Image file name and path for item

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 20
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -image_delete

Remove current image

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases:

Required: False
Position: Named
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -url

Deprecated parameter, please use Connect-SnipeitPS instead. URL of Snipe-IT system.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 21
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -apiKey

Deprecated parameter, please use Connect-SnipeitPS instead. User's API Key for Snipe-IT.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 22
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -customfields

Hashtable of custom fields and extra fields that need passing through to Snipe-IT

```yaml
Type: Hashtable
Parameter Sets: (All)
Aliases: CustomValues

Required: False
Position: 23
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -Session

Optional custom SnipeitSession instance.

```yaml
Type: SnipeitSession
Parameter Sets: (All)
Aliases:

Required: False
Position: 24
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -location_id

Current location ID of the asset. Pass $null to clear it when server policy permits.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 25
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -byod

Whether the asset is personally owned.

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: 26
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -eol_explicit

Whether asset_eol_date overrides the model's end-of-life calculation.

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: 27
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -asset_eol_date

Explicit end-of-life date, sent as yyyy-MM-dd. Pass $null to clear it.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 28
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -expected_checkin

Expected return date, sent as yyyy-MM-dd. Pass $null to clear it.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 29
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -next_audit_date

Next scheduled audit date, sent as yyyy-MM-dd. Pass $null to clear it.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 30
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -last_audit_date

Last audit timestamp. The server normalizes it to midnight on that date. Pass $null to clear it.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 31
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -last_checkin

Last checkin timestamp, sent as yyyy-MM-dd HH:mm:ss. Pass $null to clear it.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 32
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -assigned_user

User ID to check out the asset to as part of the update. Specify only one assignment target.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 33
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -assigned_asset

Asset ID to check out the asset to as part of the update. Specify only one assignment target.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 34
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -assigned_location

Location ID to check out the asset to as part of the update. Specify only one assignment target.
Null targets do not check assets in; use Reset-SnipeitAssetOwner for checkin.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 35
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -SkipPreFlight

Skips pre-flight GET checks for circular asset-to-asset assignment chains and archiving checked-out assets. Use for least-privilege accounts lacking assets.view or statuslabels.view permission.

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases:

Required: False
Position: Named
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -WhatIf

Shows what would happen if the cmdlet runs. The cmdlet is not run.

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases: wi

Required: False
Position: Named
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -Confirm

Prompts you for confirmation before running the cmdlet.

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases: cf

Required: False
Position: Named
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -ProgressAction

Action preference for progress events generated by this cmdlet.

```yaml
Type: ActionPreference
Parameter Sets: (All)
Aliases: proga

Required: False
Position: Named
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### CommonParameters
This cmdlet supports the common parameters: -Debug, -ErrorAction, -ErrorVariable, -InformationAction, -InformationVariable, -OutVariable, -OutBuffer, -PipelineVariable, -Verbose, -WarningAction, and -WarningVariable. For more information, see [about_CommonParameters](http://go.microsoft.com/fwlink/?LinkID=113216).

## INPUTS

## OUTPUTS

## NOTES

## RELATED LINKS
