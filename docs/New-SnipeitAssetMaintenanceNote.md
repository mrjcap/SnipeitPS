---
external help file: SnipeitPS-help.xml
Module Name: SnipeitPS
online version:
schema: 2.0.0
---

# New-SnipeitAssetMaintenanceNote

## SYNOPSIS

Add a maintenance journal note.

## SYNTAX

```
New-SnipeitAssetMaintenanceNote [-id] <Int32[]> [-note] <String> [[-Session] <SnipeitSession>]
 [-ProgressAction <ActionPreference>] [-WhatIf] [-Confirm] [<CommonParameters>]
```

## DESCRIPTION

POST /api/v1/maintenances/{id}/notes adds the same journal note to each supplied record without completing maintenance.
On unpatched Snipe-IT servers, maintenance notes are stored as Actionlog records with company_id set to NULL, which can expose note text across companies when Full Multiple Companies Support (FMCS) is enabled. Avoid placing tenant-sensitive information in maintenance journal notes until the server is patched.

## EXAMPLES

### Example 1

```powershell
New-SnipeitAssetMaintenanceNote -id 44 -note 'Replacement ordered' -WhatIf
```

Previews the operation without changing server data.

## PARAMETERS

### -id

One or more maintenance record IDs, each from 1 to 2147483647.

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

### -note

Journal note text. Cannot be null, empty, or whitespace.

```yaml
Type: String
Parameter Sets: (All)
Aliases:

Required: True
Position: 2
Default value: None
Accept pipeline input: True (ByPropertyName)
Accept wildcard characters: False
```

### -Session

Optional SnipeitSession instance. If omitted or null, uses the current module connection.

```yaml
Type: SnipeitSession
Parameter Sets: (All)
Aliases:

Required: False
Position: 3
Default value: None
Accept pipeline input: False
Accept wildcard characters: False
```

### -WhatIf

Shows the intended operation without sending the modifying request.

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases: wi

Required: False
Position: Named
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -Confirm

Prompts for confirmation before sending the modifying request.

```yaml
Type: SwitchParameter
Parameter Sets: (All)
Aliases: cf

Required: False
Position: Named
Default value: False
Accept pipeline input: False
Accept wildcard characters: False
```

### -ProgressAction

Controls how PowerShell displays progress records. Available in PowerShell 7.4 and later.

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

Requires a connection to a Snipe-IT server that supports this endpoint. Supports -WhatIf and -Confirm. Confirmation impact is Medium.
Warning: On unpatched Snipe-IT servers with Full Multiple Companies Support (FMCS) enabled, created maintenance journal notes have company_id = NULL and may be visible across company boundaries.

## RELATED LINKS

[Connect-SnipeitPS](Connect-SnipeitPS.md)
