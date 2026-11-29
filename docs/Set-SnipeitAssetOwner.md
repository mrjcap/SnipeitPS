---
external help file: SnipeitPS-help.xml
Module Name: SnipeitPS
online version:
schema: 2.0.0
---

# Set-SnipeitAssetOwner

## SYNOPSIS

Check out an asset to a user, location, or asset.

## SYNTAX

### ById (Default)
```
Set-SnipeitAssetOwner [-id] <Int32[]> [-assigned_id] <Int32> [[-checkout_to_type] <String>] [[-name] <String>]
 [[-note] <String>] [[-expected_checkin] <DateTime>] [[-checkout_at] <DateTime>] [[-status_id] <Int32>]
 [-requestable <Boolean>] [[-Session] <SnipeitSession>] [-SkipPreFlight] [-ProgressAction <ActionPreference>]
 [-WhatIf] [-Confirm] [<CommonParameters>]
```

### ByTag
```
Set-SnipeitAssetOwner [-tag] <String[]> [-assigned_id] <Int32> [[-checkout_to_type] <String>]
 [[-name] <String>] [[-note] <String>] [[-expected_checkin] <DateTime>] [[-checkout_at] <DateTime>]
 [[-status_id] <Int32>] [-requestable <Boolean>] [[-Session] <SnipeitSession>] [-SkipPreFlight]
 [-ProgressAction <ActionPreference>] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## DESCRIPTION

Checks out an asset to a user, location, or asset using either asset ID or asset tag.
When using asset ID, calls POST /api/v1/hardware/{id}/checkout.
When using asset tag, calls POST /api/v1/hardware/bytag/{tag}/checkout.

## EXAMPLES

### EXAMPLE 1

```powershell
Set-SnipeitAssetOwner -id 1 -assigned_id 1 -checkout_to_type user -note "Issued to employee"
```

### EXAMPLE 2

```powershell
Set-SnipeitAssetOwner -tag 'AST-0042' -assigned_id 5 -checkout_to_type location
```

## PARAMETERS

### -id

Unique ID(s) of the asset(s) to check out.

```yaml
Type: Int32[]
Parameter Sets: ById
Aliases:

Required: True
Position: 1
Default value: None
Accept pipeline input: True (ByPropertyName, ByValue)
Accept wildcard characters: False
```

### -tag

Unique asset tag(s) of the asset(s) to check out.

```yaml
Type: String[]
Parameter Sets: ByTag
Aliases: asset_tag

Required: True
Position: 1
Default value: None
Accept pipeline input: True (ByPropertyName)
Accept wildcard characters: False
```

### -assigned_id

ID of target user, location, or asset.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: True
Position: 2
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -checkout_to_type

Checkout target entity type: location, asset, or user. Defaults to user.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 3
Default value: user
Accept pipeline input: False
Accept wildcard characters: False
```

### -name

Optional new asset name during checkout.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 4
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -note

Notes about the checkout.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 5
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -expected_checkin

Optional expected check-in date.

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

### -checkout_at

Optional date to override the checkout time of now.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 7
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -status_id

Optional status ID to set on the asset during checkout.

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

### -requestable

Set whether the checked-out asset may be requested. Omitted values leave the flag unchanged.

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: Named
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
Position: 9
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -SkipPreFlight

Skips the pre-flight ancestor walk used to detect circular asset-to-asset assignment chains. Use for least-privilege accounts lacking assets.view permission or against patched servers.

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

### System.Management.Automation.PSCustomObject
## NOTES

## RELATED LINKS
