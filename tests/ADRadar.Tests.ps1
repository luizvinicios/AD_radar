$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
. (Join-Path $repoRoot "src\Comparator.ps1")
. (Join-Path $repoRoot "src\Reporter.ps1")

function New-TestSnapshot {
    param(
        [string]$CollectedAtUtc = "2026-12-06T21:00:00Z",
        [array]$Users = @(),
        [array]$PrivilegedGroups = @(),
        [string]$UsersCollectionStatus = "Collected",
        [string]$Domain = "corp.teste.local"
    )
    return [PSCustomObject]@{
        SchemaVersion         = "1.0"
        CollectedAtUtc        = $CollectedAtUtc
        Domain                = $Domain
        CollectorIdentity     = "CORP\auditor"
        UsersCollectionStatus = $UsersCollectionStatus
        Users                 = $Users
        PrivilegedGroups      = $PrivilegedGroups
        Errors                = @()
    }
}

Describe "AD Radar - Comparacao de Snapshots e Regras de Auditoria" {

    Context "Diferencas entre snapshots em grupos privilegiados" {
        It "Detecta entradas e saidas usando ObjectSID e ignora renomeacao de SamAccountName" {
            $prev = New-TestSnapshot -CollectedAtUtc "2026-11-29T21:00:00Z" -PrivilegedGroups @(
                [PSCustomObject]@{
                    Name = "Domain Admins"
                    ObjectSID = "S-1-5-21-1-512"
                    Status = "Collected"
                    ErrorMessage = $null
                    Members = @(
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1001"; ObjectGUID = "g1"; SamAccountName = "adm.antigo"; Name = "Antigo"; ObjectClass = "user" },
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1002"; ObjectGUID = "g2"; SamAccountName = "adm.renomeado.old"; Name = "Renomeado"; ObjectClass = "user" }
                    )
                }
            )

            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -PrivilegedGroups @(
                [PSCustomObject]@{
                    Name = "Domain Admins"
                    ObjectSID = "S-1-5-21-1-512"
                    Status = "Collected"
                    ErrorMessage = $null
                    Members = @(
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1002"; ObjectGUID = "g2"; SamAccountName = "adm.renomeado.new"; Name = "Renomeado"; ObjectClass = "user" },
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1003"; ObjectGUID = "g3"; SamAccountName = "adm.novo"; Name = "Novo"; ObjectClass = "user" }
                    )
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $prev
            $res.IsFirstCollection | Should Be $false
            $res.TotalGroupAdditions | Should Be 1
            $res.TotalGroupRemovals | Should Be 1
            $res.GroupDiffs[0].DiffStatus | Should Be "Alterado"
            $res.GroupDiffs[0].AddedMembers[0].SamAccountName | Should Be "adm.novo"
            $res.GroupDiffs[0].RemovedMembers[0].SamAccountName | Should Be "adm.antigo"
        }
    }

    Context "Primeira coleta (sem snapshot anterior)" {
        It "Sinaliza primeira coleta em vez de zero mudancas" {
            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -PrivilegedGroups @(
                [PSCustomObject]@{
                    Name = "Domain Admins"
                    ObjectSID = "S-1-5-21-1-512"
                    Status = "Collected"
                    ErrorMessage = $null
                    Members = @(
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1001"; ObjectGUID = "g1"; SamAccountName = "adm.ti"; Name = "Admin TI"; ObjectClass = "user" }
                    )
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $null
            $res.IsFirstCollection | Should Be $true
            $res.ChangesSummary | Should Match "Primeira coleta"
            $res.GroupDiffs[0].DiffStatus | Should Be "Primeira coleta"
            @($res.GroupDiffs[0].AddedMembers).Count | Should Be 0
            @($res.GroupDiffs[0].RemovedMembers).Count | Should Be 0
        }
    }

    Context "Coleta incompleta em grupos privilegiados" {
        It "Sinaliza dados incompletos quando consulta de grupo falha e nao reporta remocoes falsas" {
            $prev = New-TestSnapshot -CollectedAtUtc "2026-11-29T21:00:00Z" -PrivilegedGroups @(
                [PSCustomObject]@{
                    Name = "Domain Admins"
                    ObjectSID = "S-1-5-21-1-512"
                    Status = "Collected"
                    ErrorMessage = $null
                    Members = @(
                        [PSCustomObject]@{ ObjectSID = "S-1-5-21-1-1001"; ObjectGUID = "g1"; SamAccountName = "adm.ti"; Name = "Admin TI"; ObjectClass = "user" }
                    )
                }
            )

            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -PrivilegedGroups @(
                [PSCustomObject]@{
                    Name = "Domain Admins"
                    ObjectSID = "S-1-5-21-1-512"
                    Status = "Failed"
                    ErrorMessage = "Access is denied"
                    Members = @()
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $prev
            $res.HasIncompleteData | Should Be $true
            $res.IncompleteGroupsCount | Should Be 1
            $res.TotalGroupRemovals | Should Be 0
            $res.GroupDiffs[0].DiffStatus | Should Be "Dados incompletos"
            $res.GroupDiffs[0].HasIncompleteData | Should Be $true
            @($res.GroupDiffs[0].RemovedMembers).Count | Should Be 0
        }
    }

    Context "Contas inativas, sem logon registrado e recem-criadas" {
        It "Separa contas sem logon de inativas e nao sinaliza conta recem-criada como antiga" {
            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -Users @(
                [PSCustomObject]@{
                    SamAccountName = "usr.inativo"
                    DisplayName = "Usuario Inativo"
                    ObjectSID = "S-1-5-21-1-2001"
                    Enabled = $true
                    LastLogonDateUtc = "2026-07-01T10:00:00Z"
                    WhenCreatedUtc = "2023-01-01T10:00:00Z"
                    PasswordNeverExpires = $false
                },
                [PSCustomObject]@{
                    SamAccountName = "usr.semlogon.antigo"
                    DisplayName = "Sem Logon Antigo"
                    ObjectSID = "S-1-5-21-1-2002"
                    Enabled = $true
                    LastLogonDateUtc = $null
                    WhenCreatedUtc = "2025-01-01T10:00:00Z"
                    PasswordNeverExpires = $false
                },
                [PSCustomObject]@{
                    SamAccountName = "usr.recem.criado"
                    DisplayName = "Recem Criado"
                    ObjectSID = "S-1-5-21-1-2003"
                    Enabled = $true
                    LastLogonDateUtc = $null
                    WhenCreatedUtc = "2026-12-01T10:00:00Z"
                    PasswordNeverExpires = $false
                },
                [PSCustomObject]@{
                    SamAccountName = "usr.desabilitado"
                    DisplayName = "Desabilitado"
                    ObjectSID = "S-1-5-21-1-2004"
                    Enabled = $false
                    LastLogonDateUtc = "2025-01-01T10:00:00Z"
                    WhenCreatedUtc = "2023-01-01T10:00:00Z"
                    PasswordNeverExpires = $false
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $null -InactiveDaysThreshold 90

            @($res.InactiveAccounts).Count | Should Be 1
            $res.InactiveAccounts[0].SamAccountName | Should Be "usr.inativo"

            @($res.NeverLoggedOnAccounts).Count | Should Be 1
            $res.NeverLoggedOnAccounts[0].SamAccountName | Should Be "usr.semlogon.antigo"

            @($res.RecentNeverLoggedOnIgnored).Count | Should Be 1
            $res.RecentNeverLoggedOnIgnored[0].SamAccountName | Should Be "usr.recem.criado"
        }
    }

    Context "Senhas sem expiracao e excecoes vencidas" {
        It "Separa excecoes vigentes e volta a alertar quando a excecao esta vencida" {
            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -Users @(
                [PSCustomObject]@{
                    SamAccountName = "svc.vigente"
                    DisplayName = "Servico Vigente"
                    ObjectSID = "S-1-5-21-1-3001"
                    Enabled = $true
                    LastLogonDateUtc = "2026-12-05T10:00:00Z"
                    WhenCreatedUtc = "2024-01-01T10:00:00Z"
                    PasswordNeverExpires = $true
                },
                [PSCustomObject]@{
                    SamAccountName = "svc.vencida"
                    DisplayName = "Servico Vencido"
                    ObjectSID = "S-1-5-21-1-3002"
                    Enabled = $true
                    LastLogonDateUtc = "2026-12-05T10:00:00Z"
                    WhenCreatedUtc = "2024-01-01T10:00:00Z"
                    PasswordNeverExpires = $true
                },
                [PSCustomObject]@{
                    SamAccountName = "usr.sem.excecao"
                    DisplayName = "Sem Excecao"
                    ObjectSID = "S-1-5-21-1-3003"
                    Enabled = $true
                    LastLogonDateUtc = "2026-12-05T10:00:00Z"
                    WhenCreatedUtc = "2024-01-01T10:00:00Z"
                    PasswordNeverExpires = $true
                }
            )

            $exceptions = @(
                [PSCustomObject]@{
                    SamAccountName = "svc.vigente"
                    ObjectSID = "S-1-5-21-1-3001"
                    Reason = "Backup"
                    ApprovedBy = "IAM"
                    ExpiresAt = "2027-06-30"
                },
                [PSCustomObject]@{
                    SamAccountName = "svc.vencida"
                    ObjectSID = "S-1-5-21-1-3002"
                    Reason = "Legado"
                    ApprovedBy = "TI"
                    ExpiresAt = "2026-06-01"
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $null -Exceptions $exceptions

            @($res.ApprovedPasswordExceptions).Count | Should Be 1
            $res.ApprovedPasswordExceptions[0].SamAccountName | Should Be "svc.vigente"

            @($res.PasswordNeverExpiresAlerts).Count | Should Be 2
            $expiredAlert = $res.PasswordNeverExpiresAlerts | Where-Object { $_.SamAccountName -eq "svc.vencida" }
            $expiredAlert.AlertType | Should Be "Exceção vencida"

            $noExAlert = $res.PasswordNeverExpiresAlerts | Where-Object { $_.SamAccountName -eq "usr.sem.excecao" }
            $noExAlert.AlertType | Should Be "Sem exceção aprovada"
        }
    }

    Context "Seguranca do relatorio HTML (escape de texto)" {
        It "Escapa tags HTML e scripts vindos de atributos do AD" {
            $curr = New-TestSnapshot -CollectedAtUtc "2026-12-06T21:00:00Z" -Domain 'evil<script>alert(1)</script>.local' -Users @(
                [PSCustomObject]@{
                    SamAccountName = "xss.user"
                    DisplayName = '<img src=x onerror=alert(1)>'
                    ObjectSID = "S-1-5-21-1-4001"
                    Enabled = $true
                    LastLogonDateUtc = "2026-01-01T10:00:00Z"
                    WhenCreatedUtc = "2023-01-01T10:00:00Z"
                    PasswordNeverExpires = $false
                }
            )

            $res = Compare-ADRadarSnapshots -CurrentSnapshot $curr -PreviousSnapshot $null
            $html = New-ADRadarHtmlReport -ComparisonResult $res -Mode "Demo"

            $html | Should Not Match "<script>alert\(1\)</script>"
            $html | Should Not Match "<img src=x onerror=alert\(1\)>"
            $html | Should Match "&lt;script&gt;alert\(1\)&lt;/script&gt;"
            $html | Should Match "&lt;img src=x onerror=alert\(1\)&gt;"
        }
    }
}
