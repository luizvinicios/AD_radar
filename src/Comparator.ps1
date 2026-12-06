function ConvertFrom-UtcIsoString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $Value,

        [Parameter(Mandatory = $false)]
        [switch]$AsEndOfDay
    )

    if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) {
        return $null
    }

    $str = ([string]$Value).Trim()
    $styles = [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal
    $parsed = [datetime]::MinValue

    if ([datetime]::TryParse($str, [System.Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$parsed)) {
        if ($AsEndOfDay -and $str -match '^\d{4}-\d{2}-\d{2}$') {
            return [datetime]::SpecifyKind($parsed.Date.AddDays(1).AddSeconds(-1), [System.DateTimeKind]::Utc)
        }
        return $parsed.ToUniversalTime()
    }

    return $null
}

function Get-StableMemberIdentifier {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Member
    )

    if ($Member.ObjectSID -and -not [string]::IsNullOrWhiteSpace([string]$Member.ObjectSID)) {
        return "SID:$($Member.ObjectSID)"
    }
    if ($Member.ObjectGUID -and -not [string]::IsNullOrWhiteSpace([string]$Member.ObjectGUID)) {
        return "GUID:$($Member.ObjectGUID)"
    }
    return "SAM:$($Member.SamAccountName)"
}

function Get-GroupMatchKey {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Group
    )

    if ($Group.ObjectSID -and -not [string]::IsNullOrWhiteSpace([string]$Group.ObjectSID)) {
        return "SID:$($Group.ObjectSID)"
    }
    return "NAME:$($Group.Name.ToLowerInvariant())"
}

function Format-GroupChangesSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [bool]$IsFirstCollection,

        [Parameter(Mandatory = $true)]
        [int]$TotalAdded,

        [Parameter(Mandatory = $true)]
        [int]$TotalRemoved,

        [Parameter(Mandatory = $true)]
        [int]$IncompleteCount
    )

    if ($IsFirstCollection) {
        $base = "Primeira coleta (sem snapshot anterior para comparar grupos privilegiados)"
        if ($IncompleteCount -gt 0) {
            return "$base; dados incompletos em $IncompleteCount grupo(s)"
        }
        return $base
    }

    $inText = if ($TotalAdded -eq 1) { "1 entrada" } else { "$TotalAdded entradas" }
    $outText = if ($TotalRemoved -eq 1) { "1 saída" } else { "$TotalRemoved saídas" }
    $summary = "$inText e $outText em grupos privilegiados"

    if ($IncompleteCount -gt 0) {
        $summary += " (dados incompletos em $IncompleteCount grupo(s))"
    }

    return $summary
}

function Compare-ADRadarSnapshots {
    <#
    .SYNOPSIS
        Compara um snapshot atual do AD com um snapshot anterior (opcional) e aplica regras de auditoria.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $CurrentSnapshot,

        [Parameter(Mandatory = $false)]
        $PreviousSnapshot = $null,

        [Parameter(Mandatory = $false)]
        [int]$InactiveDaysThreshold = 90,

        [Parameter(Mandatory = $false)]
        $Exceptions = @()
    )

    $referenceUtc = ConvertFrom-UtcIsoString -Value $CurrentSnapshot.CollectedAtUtc
    if ($null -eq $referenceUtc) {
        $referenceUtc = [datetime]::UtcNow
    }

    $previousUtc = $null
    if ($null -ne $PreviousSnapshot -and $PreviousSnapshot.CollectedAtUtc) {
        $previousUtc = ConvertFrom-UtcIsoString -Value $PreviousSnapshot.CollectedAtUtc
    }

    $cutoffUtc = $referenceUtc.AddDays(-$InactiveDaysThreshold)

    # 1. Contas inativas e sem logon registrado
    $inactiveAccounts = New-Object System.Collections.Generic.List[object]
    $neverLoggedOnAccounts = New-Object System.Collections.Generic.List[object]
    $recentNeverLoggedOnIgnored = New-Object System.Collections.Generic.List[object]

    $usersIncomplete = ($CurrentSnapshot.UsersCollectionStatus -eq "Failed")
    $enabledUsers = @($CurrentSnapshot.Users | Where-Object { $_.Enabled -eq $true })

    foreach ($user in $enabledUsers) {
        $lastLogonUtc = ConvertFrom-UtcIsoString -Value $user.LastLogonDateUtc
        $whenCreatedUtc = ConvertFrom-UtcIsoString -Value $user.WhenCreatedUtc

        if ($null -ne $lastLogonUtc) {
            if ($lastLogonUtc -lt $cutoffUtc) {
                $daysInactive = [int][math]::Floor(($referenceUtc - $lastLogonUtc).TotalDays)
                $inactiveAccounts.Add([PSCustomObject]@{
                    SamAccountName   = $user.SamAccountName
                    DisplayName      = $user.DisplayName
                    ObjectSID        = $user.ObjectSID
                    LastLogonDateUtc = $user.LastLogonDateUtc
                    WhenCreatedUtc   = $user.WhenCreatedUtc
                    DaysInactive     = $daysInactive
                    Category         = "Inativa"
                })
            }
        }
        else {
            # Conta sem logon registrado: usa data de criacao para nao sinalizar conta recem-criada como antiga
            if ($null -ne $whenCreatedUtc -and $whenCreatedUtc -ge $cutoffUtc) {
                $recentNeverLoggedOnIgnored.Add([PSCustomObject]@{
                    SamAccountName = $user.SamAccountName
                    DisplayName    = $user.DisplayName
                    WhenCreatedUtc = $user.WhenCreatedUtc
                })
            }
            else {
                $daysSinceCreated = if ($null -ne $whenCreatedUtc) {
                    [int][math]::Floor(($referenceUtc - $whenCreatedUtc).TotalDays)
                } else {
                    $null
                }
                $neverLoggedOnAccounts.Add([PSCustomObject]@{
                    SamAccountName   = $user.SamAccountName
                    DisplayName      = $user.DisplayName
                    ObjectSID        = $user.ObjectSID
                    LastLogonDateUtc = $null
                    WhenCreatedUtc   = $user.WhenCreatedUtc
                    DaysSinceCreated = $daysSinceCreated
                    Category         = "Sem logon registrado"
                })
            }
        }
    }

    # 2. Grupos privilegiados
    $isFirstCollection = ($null -eq $PreviousSnapshot)
    $groupDiffs = New-Object System.Collections.Generic.List[object]
    $totalAdded = 0
    $totalRemoved = 0
    $incompleteGroupsCount = 0

    $currentGroups = @($CurrentSnapshot.PrivilegedGroups)

    if ($isFirstCollection) {
        foreach ($cg in $currentGroups) {
            $isIncomplete = ($cg.Status -ne "Collected")
            if ($isIncomplete) {
                $incompleteGroupsCount++
            }
            $memberCount = if ($cg.Members) { @($cg.Members).Count } else { 0 }

            $groupDiffs.Add([PSCustomObject]@{
                GroupName        = $cg.Name
                ObjectSID        = $cg.ObjectSID
                DiffStatus       = if ($isIncomplete) { "Dados incompletos" } else { "Primeira coleta" }
                HasIncompleteData = $isIncomplete
                IncompleteReason = if ($isIncomplete) { $cg.ErrorMessage } else { $null }
                CurrentCount     = $memberCount
                PreviousCount    = $null
                AddedMembers     = @()
                RemovedMembers   = @()
            })
        }
    }
    else {
        $prevGroups = @($PreviousSnapshot.PrivilegedGroups)
        $prevByKey = @{}
        $currByKey = @{}
        $orderedKeys = New-Object System.Collections.Generic.List[string]

        foreach ($pg in $prevGroups) {
            $k = Get-GroupMatchKey -Group $pg
            $prevByKey[$k] = $pg
            if (-not $orderedKeys.Contains($k)) { $orderedKeys.Add($k) }
        }
        foreach ($cg in $currentGroups) {
            $k = Get-GroupMatchKey -Group $cg
            $currByKey[$k] = $cg
            if (-not $orderedKeys.Contains($k)) { $orderedKeys.Add($k) }
        }

        foreach ($k in $orderedKeys) {
            $pg = if ($prevByKey.ContainsKey($k)) { $prevByKey[$k] } else { $null }
            $cg = if ($currByKey.ContainsKey($k)) { $currByKey[$k] } else { $null }
            $displayGroupName = if ($cg) { $cg.Name } else { $pg.Name }
            $displayGroupSid = if ($cg -and $cg.ObjectSID) { $cg.ObjectSID } elseif ($pg) { $pg.ObjectSID } else { $null }

            $incompleteReason = $null
            if ($null -eq $cg) {
                $incompleteReason = "Grupo ausente ou não coletado no snapshot atual."
            }
            elseif ($cg.Status -ne "Collected") {
                $incompleteReason = if ($cg.ErrorMessage) { "Falha na coleta atual: $($cg.ErrorMessage)" } else { "Falha na coleta atual do grupo." }
            }
            elseif ($null -eq $pg) {
                $incompleteReason = "Grupo ausente no snapshot anterior."
            }
            elseif ($pg.Status -ne "Collected") {
                $incompleteReason = if ($pg.ErrorMessage) { "Falha na coleta anterior: $($pg.ErrorMessage)" } else { "Falha na coleta anterior do grupo." }
            }

            if ($incompleteReason) {
                $incompleteGroupsCount++
                $groupDiffs.Add([PSCustomObject]@{
                    GroupName         = $displayGroupName
                    ObjectSID         = $displayGroupSid
                    DiffStatus        = "Dados incompletos"
                    HasIncompleteData = $true
                    IncompleteReason  = $incompleteReason
                    CurrentCount      = if ($cg -and $cg.Status -eq "Collected" -and $cg.Members) { @($cg.Members).Count } else { $null }
                    PreviousCount     = if ($pg -and $pg.Status -eq "Collected" -and $pg.Members) { @($pg.Members).Count } else { $null }
                    AddedMembers      = @()
                    RemovedMembers    = @()
                })
                continue
            }

            # Ambos coletados: compara por identificador estavel (SID/GUID), nunca por nome
            $prevMembersMap = @{}
            foreach ($m in @($pg.Members)) {
                $id = Get-StableMemberIdentifier -Member $m
                $prevMembersMap[$id] = $m
            }

            $currMembersMap = @{}
            foreach ($m in @($cg.Members)) {
                $id = Get-StableMemberIdentifier -Member $m
                $currMembersMap[$id] = $m
            }

            $added = New-Object System.Collections.Generic.List[object]
            foreach ($id in $currMembersMap.Keys) {
                if (-not $prevMembersMap.ContainsKey($id)) {
                    $added.Add($currMembersMap[$id])
                }
            }

            $removed = New-Object System.Collections.Generic.List[object]
            foreach ($id in $prevMembersMap.Keys) {
                if (-not $currMembersMap.ContainsKey($id)) {
                    $removed.Add($prevMembersMap[$id])
                }
            }

            $totalAdded += $added.Count
            $totalRemoved += $removed.Count

            $diffStatus = if ($added.Count -gt 0 -or $removed.Count -gt 0) { "Alterado" } else { "Sem alterações" }

            $groupDiffs.Add([PSCustomObject]@{
                GroupName         = $displayGroupName
                ObjectSID         = $displayGroupSid
                DiffStatus        = $diffStatus
                HasIncompleteData = $false
                IncompleteReason  = $null
                CurrentCount      = @($cg.Members).Count
                PreviousCount     = @($pg.Members).Count
                AddedMembers      = $added.ToArray()
                RemovedMembers    = $removed.ToArray()
            })
        }
    }

    # 3. Senhas sem expiracao
    $passwordAlerts = New-Object System.Collections.Generic.List[object]
    $approvedExceptions = New-Object System.Collections.Generic.List[object]

    $pneUsers = @($enabledUsers | Where-Object { $_.PasswordNeverExpires -eq $true })
    $exceptionsList = @($Exceptions)

    foreach ($user in $pneUsers) {
        $matchedException = $null
        foreach ($ex in $exceptionsList) {
            if ($ex.ObjectSID -and $user.ObjectSID -and ($ex.ObjectSID -eq $user.ObjectSID)) {
                $matchedException = $ex
                break
            }
            if ($ex.SamAccountName -and $user.SamAccountName -and ($ex.SamAccountName.Equals($user.SamAccountName, [System.StringComparison]::OrdinalIgnoreCase))) {
                $matchedException = $ex
                break
            }
        }

        if ($null -ne $matchedException) {
            $expiresUtc = ConvertFrom-UtcIsoString -Value $matchedException.ExpiresAt -AsEndOfDay
            if ($null -ne $expiresUtc -and $expiresUtc -ge $referenceUtc) {
                $approvedExceptions.Add([PSCustomObject]@{
                    SamAccountName = $user.SamAccountName
                    DisplayName    = $user.DisplayName
                    ObjectSID      = $user.ObjectSID
                    Reason         = $matchedException.Reason
                    ApprovedBy     = $matchedException.ApprovedBy
                    ExpiresAt      = $matchedException.ExpiresAt
                    Status         = "Exceção vigente"
                })
            }
            else {
                $passwordAlerts.Add([PSCustomObject]@{
                    SamAccountName = $user.SamAccountName
                    DisplayName    = $user.DisplayName
                    ObjectSID      = $user.ObjectSID
                    AlertType      = "Exceção vencida"
                    Reason         = $matchedException.Reason
                    ApprovedBy     = $matchedException.ApprovedBy
                    ExpiresAt      = $matchedException.ExpiresAt
                })
            }
        }
        else {
            $passwordAlerts.Add([PSCustomObject]@{
                SamAccountName = $user.SamAccountName
                DisplayName    = $user.DisplayName
                ObjectSID      = $user.ObjectSID
                AlertType      = "Sem exceção aprovada"
                Reason         = $null
                ApprovedBy     = $null
                ExpiresAt      = $null
            })
        }
    }

    $hasIncompleteData = $usersIncomplete -or ($incompleteGroupsCount -gt 0)
    $changesSummary = Format-GroupChangesSummary `
        -IsFirstCollection $isFirstCollection `
        -TotalAdded $totalAdded `
        -TotalRemoved $totalRemoved `
        -IncompleteCount $incompleteGroupsCount

    return [PSCustomObject]@{
        GeneratedAtUtc                = [datetime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
        CurrentCollectedAtUtc         = $CurrentSnapshot.CollectedAtUtc
        PreviousCollectedAtUtc        = if ($PreviousSnapshot) { $PreviousSnapshot.CollectedAtUtc } else { $null }
        Domain                        = $CurrentSnapshot.Domain
        CollectorIdentity             = $CurrentSnapshot.CollectorIdentity
        InactiveDaysThreshold         = $InactiveDaysThreshold
        IsFirstCollection             = $isFirstCollection
        HasIncompleteData             = $hasIncompleteData
        UsersCollectionIncomplete     = $usersIncomplete
        IncompleteGroupsCount         = $incompleteGroupsCount
        ChangesSummary                = $changesSummary
        TotalGroupAdditions           = $totalAdded
        TotalGroupRemovals            = $totalRemoved
        InactiveAccounts              = @($inactiveAccounts.ToArray() | Sort-Object -Property DaysInactive -Descending)
        NeverLoggedOnAccounts         = @($neverLoggedOnAccounts.ToArray() | Sort-Object -Property SamAccountName)
        RecentNeverLoggedOnIgnored    = $recentNeverLoggedOnIgnored.ToArray()
        GroupDiffs                    = $groupDiffs.ToArray()
        PasswordNeverExpiresAlerts    = @($passwordAlerts.ToArray() | Sort-Object -Property AlertType, SamAccountName)
        ApprovedPasswordExceptions    = @($approvedExceptions.ToArray() | Sort-Object -Property SamAccountName)
        CollectionErrors              = @($CurrentSnapshot.Errors)
    }
}
