function ConvertTo-UtcIsoString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $DateValue
    )

    if ($null -eq $DateValue -or [string]::IsNullOrWhiteSpace([string]$DateValue)) {
        return $null
    }

    $dt = [datetime]$DateValue
    return $dt.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
}

function Get-ADRadarSnapshot {
    <#
    .SYNOPSIS
        Executa coleta defensiva e somente leitura do Active Directory local.
    .DESCRIPTION
        Utiliza a identidade autenticada atual e o modulo ActiveDirectory (RSAT)
        para coletar usuarios habilitados e membros diretos de grupos privilegiados.
        Nao solicita credenciais e nao realiza alteracoes no dominio.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$TargetGroups
    )

    if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
        throw "O modulo 'ActiveDirectory' (RSAT) nao foi encontrado. Instale o RSAT ou execute com -Mode Demo."
    }

    Import-Module ActiveDirectory -ErrorAction Stop

    $collectedAtUtc = [datetime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ")
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    $errors = New-Object System.Collections.Generic.List[string]

    $domainName = $env:USERDNSDOMAIN
    try {
        $adDomain = Get-ADDomain -ErrorAction Stop
        if ($adDomain -and $adDomain.DNSRoot) {
            $domainName = $adDomain.DNSRoot
        }
    }
    catch {
        $errors.Add("Falha ao consultar Get-ADDomain: $($_.Exception.Message)")
    }

    $users = @()
    $usersStatus = "Collected"
    try {
        $rawUsers = @(Get-ADUser -Filter "Enabled -eq 'True'" -Properties Enabled, LastLogonDate, whenCreated, PasswordNeverExpires, DisplayName, UserPrincipalName -ErrorAction Stop)
        $users = @(foreach ($u in $rawUsers) {
            [PSCustomObject]@{
                ObjectGUID           = if ($u.ObjectGUID) { $u.ObjectGUID.ToString() } else { $null }
                ObjectSID            = if ($u.SID) { $u.SID.Value } else { $null }
                SamAccountName       = $u.SamAccountName
                DisplayName          = $u.DisplayName
                UserPrincipalName    = $u.UserPrincipalName
                Enabled              = [bool]$u.Enabled
                LastLogonDateUtc     = ConvertTo-UtcIsoString -DateValue $u.LastLogonDate
                WhenCreatedUtc       = ConvertTo-UtcIsoString -DateValue $u.whenCreated
                PasswordNeverExpires = [bool]$u.PasswordNeverExpires
                DistinguishedName    = $u.DistinguishedName
            }
        })
    }
    catch {
        $usersStatus = "Failed"
        $errors.Add("Falha ao consultar usuarios do AD: $($_.Exception.Message)")
    }

    $groups = @(foreach ($groupName in $TargetGroups) {
        try {
            $adGroup = Get-ADGroup -Identity $groupName -Properties ObjectGUID, SID -ErrorAction Stop
            # MVP cobre apenas membros diretos (sem -Recursive).
            $rawMembers = @(Get-ADGroupMember -Identity $adGroup.DistinguishedName -ErrorAction Stop)
            $members = @(foreach ($m in $rawMembers) {
                [PSCustomObject]@{
                    ObjectSID      = if ($m.SID) { $m.SID.Value } else { $null }
                    ObjectGUID     = if ($m.ObjectGUID) { $m.ObjectGUID.ToString() } else { $null }
                    SamAccountName = $m.SamAccountName
                    Name           = $m.Name
                    ObjectClass    = $m.objectClass
                }
            })

            [PSCustomObject]@{
                Name         = $adGroup.Name
                ObjectSID    = if ($adGroup.SID) { $adGroup.SID.Value } else { $null }
                ObjectGUID   = if ($adGroup.ObjectGUID) { $adGroup.ObjectGUID.ToString() } else { $null }
                Status       = "Collected"
                ErrorMessage = $null
                Members      = $members
            }
        }
        catch {
            $errMsg = $_.Exception.Message
            $errors.Add("Falha ao coletar grupo '$groupName': $errMsg")
            [PSCustomObject]@{
                Name         = $groupName
                ObjectSID    = $null
                ObjectGUID   = $null
                Status       = "Failed"
                ErrorMessage = $errMsg
                Members      = @()
            }
        }
    })

    return [PSCustomObject]@{
        SchemaVersion         = "1.0"
        CollectedAtUtc        = $collectedAtUtc
        Domain                = $domainName
        CollectorIdentity     = $identity
        CollectionScope       = [PSCustomObject]@{
            DirectMembersOnly  = $true
            LastLogonAttribute = "LastLogonDate (lastLogonTimestamp, aproximado)"
            TargetGroups       = @($TargetGroups)
        }
        UsersCollectionStatus = $usersStatus
        Users                 = $users
        PrivilegedGroups      = $groups
        Errors                = @($errors)
    }
}

function Save-ADRadarSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $Snapshot,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $parentDir = Split-Path -Path $Path -Parent
    if ($parentDir -and -not (Test-Path -Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $json = $Snapshot | ConvertTo-Json -Depth 10
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)
}
