---
external help file: SnipeitPS-help.xml
Module Name: SnipeitPS
online version:
schema: 2.0.0
---

# Set-SnipeitAssetMaintenance

## SYNOPSIS

Set properties of a Snipe-IT Asset Maintenance

## SYNTAX

```
Set-SnipeitAssetMaintenance [-id] <Int32[]> [[-asset_id] <Int32>] [[-supplier_id] <Int32>]
 [[-asset_maintenance_type] <String>] [[-title] <String>] [[-start_date] <DateTime>]
 [[-expected_completion_date] <DateTime>] [[-is_warranty] <Boolean>] [[-cost] <Decimal>] [[-notes] <String>]
 [[-assigned_to] <Int32>] [[-checked_out_to_id] <Int32>] [[-checked_out_to_type] <String>]
 [[-responsible_party_id] <Int32>] [[-RequestType] <String>] [[-Session] <SnipeitSession>] [[-url] <String>]
 [[-completed_at] <DateTime>] [[-completed_by] <Int32>] [[-asset_maintenance_time] <Int32>] [-Force]
 [-SkipPreFlight] [-ProgressAction <ActionPreference>] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## DESCRIPTION

Update an asset maintenance record in the Snipe-IT system.

## EXAMPLES

### EXAMPLE 1

```powershell
Set-SnipeitAssetMaintenance -id 1 -title "Updated maintenance"
```

## PARAMETERS

### -id

An ID of a specific Asset Maintenance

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

### -asset_id

ID of the asset

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 2
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -supplier_id

Optional positive supplier ID. Pass null to clear the supplier.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 3
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -asset_maintenance_type

Existing numeric maintenance type ID or exact unique catalog name. Omit to preserve the current type.
Names are resolved through the server's maintenance-types catalog.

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

### -title

Title of maintenance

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

### -start_date

Start date of maintenance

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

### -expected_completion_date

Nullable expected completion date. completion_date is a legacy alias.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases: completion_date

Required: False
Position: 7
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -is_warranty

Whether maintenance is under warranty

```yaml
Type: Boolean
Parameter Sets: (All)
Aliases:

Required: False
Position: 8
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -cost

Nullable cost of maintenance. The server normalizes zero to null.

```yaml
Type: Decimal
Parameter Sets: (All)
Aliases:

Required: False
Position: 9
Default value: 0
Accept pipeline input: False
Accept wildcard characters: False
```

### -notes

Notes about the maintenance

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

### -assigned_to

Unsupported legacy input, rejected before HTTP. No automatic relationship mapping is possible.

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

### -checked_out_to_id

Checkout snapshot ID, not the responsible user. Supply with checked_out_to_type, or both null to clear.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 12
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -checked_out_to_type

Checkout snapshot entity type: User, Asset or Location. This does not check out the underlying asset.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 13
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -responsible_party_id

Nullable ID of the User responsible for maintenance, not the asset checkout snapshot.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases: responsible_party

Required: False
Position: 14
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
Position: 15
Default value: Patch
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
Position: 16
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -url

Related URL, up to 255 characters. An empty value clears the URL.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: False
Position: 17
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -completed_at

Nullable actual completion timestamp. Must fall between start_date and the server's current time.

```yaml
Type: DateTime
Parameter Sets: (All)
Aliases:

Required: False
Position: 18
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -completed_by

Nullable positive ID of the user who completed the maintenance.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 19
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -asset_maintenance_time

Nullable recorded maintenance duration in days. Zero is preserved in the request.

```yaml
Type: Int32
Parameter Sets: (All)
Aliases:

Required: False
Position: 20
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -Force

Allows clearing completed_at on an already-completed maintenance or reparenting a maintenance across companies.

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

### -SkipPreFlight

Skips pre-flight GET /api/v1/maintenances/{id} checks guarding deleted parent assets, completion date ordering, un-completion, and cross-company reparenting.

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
