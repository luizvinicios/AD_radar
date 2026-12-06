Add-Type -AssemblyName System.Web -ErrorAction SilentlyContinue

function ConvertTo-HtmlSafeText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $false)]
        $Text
    )

    if ($null -eq $Text) {
        return ""
    }

    return [System.Net.WebUtility]::HtmlEncode([string]$Text)
}

function New-ADRadarHtmlReport {
    <#
    .SYNOPSIS
        Gera relatorio HTML offline e auto-contido a partir do resultado da comparacao.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $ComparisonResult,

        [Parameter(Mandatory = $false)]
        [ValidateSet("Demo", "Real")]
        [string]$Mode = "Real"
    )

    $sb = New-Object System.Text.StringBuilder

    $domainSafe = ConvertTo-HtmlSafeText $ComparisonResult.Domain
    $identitySafe = ConvertTo-HtmlSafeText $ComparisonResult.CollectorIdentity
    $currentUtcSafe = ConvertTo-HtmlSafeText $ComparisonResult.CurrentCollectedAtUtc
    $prevUtcSafe = if ($ComparisonResult.PreviousCollectedAtUtc) {
        ConvertTo-HtmlSafeText $ComparisonResult.PreviousCollectedAtUtc
    } else {
        "N/A (Primeira coleta)"
    }
    $summarySafe = ConvertTo-HtmlSafeText $ComparisonResult.ChangesSummary
    $modeLabel = if ($Mode -eq "Demo") { "Modo Demo (Dados Fictícios)" } else { "Coleta Real (Somente Leitura)" }
    $modeBadgeClass = if ($Mode -eq "Demo") { "badge-info" } else { "badge-ok" }

    $inactiveCount = @($ComparisonResult.InactiveAccounts).Count
    $neverLogonCount = @($ComparisonResult.NeverLoggedOnAccounts).Count
    $recentIgnoredCount = @($ComparisonResult.RecentNeverLoggedOnIgnored).Count
    $pneAlertsCount = @($ComparisonResult.PasswordNeverExpiresAlerts).Count
    $pneApprovedCount = @($ComparisonResult.ApprovedPasswordExceptions).Count
    $threshold = [int]$ComparisonResult.InactiveDaysThreshold

    $groupKpiValue = if ($ComparisonResult.IsFirstCollection) {
        "Primeira coleta"
    } else {
        "+$($ComparisonResult.TotalGroupAdditions) / -$($ComparisonResult.TotalGroupRemovals)"
    }

    [void]$sb.AppendLine(@"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>AD Radar — Relatório de Auditoria ($domainSafe)</title>
<style>
  :root {
    --bg: #0f172a;
    --surface: #1e293b;
    --surface-2: #263348;
    --border: #334155;
    --text: #f1f5f9;
    --muted: #94a3b8;
    --accent: #38bdf8;
    --ok: #22c55e;
    --ok-bg: rgba(34, 197, 94, 0.14);
    --warn: #f59e0b;
    --warn-bg: rgba(245, 158, 11, 0.14);
    --danger: #ef4444;
    --danger-bg: rgba(239, 68, 68, 0.15);
    --info: #38bdf8;
    --info-bg: rgba(56, 189, 248, 0.14);
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    padding: 24px;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif;
    background: var(--bg);
    color: var(--text);
    line-height: 1.5;
  }
  .container { max-width: 1180px; margin: 0 auto; }
  header {
    display: flex;
    flex-wrap: wrap;
    justify-content: space-between;
    align-items: flex-start;
    gap: 16px;
    padding-bottom: 20px;
    border-bottom: 1px solid var(--border);
    margin-bottom: 20px;
  }
  h1 { margin: 0 0 6px 0; font-size: 1.75rem; letter-spacing: -0.02em; }
  h2 { margin: 28px 0 12px 0; font-size: 1.2rem; border-left: 4px solid var(--accent); padding-left: 10px; }
  h3 { margin: 18px 0 10px 0; font-size: 1rem; color: var(--muted); }
  .meta { color: var(--muted); font-size: 0.9rem; }
  .meta strong { color: var(--text); }
  .badge {
    display: inline-block;
    padding: 3px 10px;
    border-radius: 999px;
    font-size: 0.78rem;
    font-weight: 600;
    letter-spacing: 0.02em;
  }
  .badge-ok { background: var(--ok-bg); color: var(--ok); border: 1px solid rgba(34,197,94,0.35); }
  .badge-warn { background: var(--warn-bg); color: var(--warn); border: 1px solid rgba(245,158,11,0.35); }
  .badge-danger { background: var(--danger-bg); color: var(--danger); border: 1px solid rgba(239,68,68,0.35); }
  .badge-info { background: var(--info-bg); color: var(--info); border: 1px solid rgba(56,189,248,0.35); }
  .badge-muted { background: rgba(148,163,184,0.14); color: var(--muted); border: 1px solid rgba(148,163,184,0.3); }

  .summary-banner {
    background: var(--surface);
    border: 1px solid var(--border);
    border-left: 4px solid var(--accent);
    border-radius: 8px;
    padding: 16px 20px;
    margin-bottom: 20px;
  }
  .summary-banner.has-incomplete { border-left-color: var(--warn); }
  .summary-title { font-size: 0.82rem; text-transform: uppercase; color: var(--muted); letter-spacing: 0.06em; margin-bottom: 4px; }
  .summary-text { font-size: 1.15rem; font-weight: 600; }

  .kpi-grid {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
    gap: 14px;
    margin-bottom: 24px;
  }
  .kpi-card {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 16px;
  }
  .kpi-label { font-size: 0.85rem; color: var(--muted); margin-bottom: 6px; }
  .kpi-value { font-size: 1.65rem; font-weight: 700; }
  .kpi-sub { font-size: 0.8rem; color: var(--muted); margin-top: 4px; }

  .panel {
    background: var(--surface);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 16px 20px;
    margin-bottom: 20px;
  }
  .scope-list { margin: 8px 0 0 18px; padding: 0; color: var(--muted); font-size: 0.92rem; }
  .scope-list li { margin-bottom: 6px; }
  .scope-list strong { color: var(--text); }

  table { width: 100%; border-collapse: collapse; margin-top: 8px; font-size: 0.9rem; }
  th, td { text-align: left; padding: 10px 12px; border-bottom: 1px solid var(--border); vertical-align: top; }
  th { color: var(--muted); font-weight: 600; font-size: 0.82rem; text-transform: uppercase; letter-spacing: 0.04em; background: var(--surface-2); }
  tr:last-child td { border-bottom: none; }
  code { font-family: Consolas, "Courier New", monospace; font-size: 0.85rem; background: rgba(15,23,42,0.6); padding: 2px 6px; border-radius: 4px; }
  .member-pill { display: inline-block; margin: 2px 4px 2px 0; padding: 2px 8px; border-radius: 4px; font-size: 0.82rem; }
  .member-add { background: var(--ok-bg); color: var(--ok); border: 1px solid rgba(34,197,94,0.3); }
  .member-rem { background: var(--danger-bg); color: var(--danger); border: 1px solid rgba(239,68,68,0.3); }
  .empty-state { color: var(--muted); font-style: italic; padding: 8px 0; }
  footer { margin-top: 32px; padding-top: 16px; border-top: 1px solid var(--border); color: var(--muted); font-size: 0.82rem; text-align: center; }
</style>
</head>
<body>
<div class="container">
  <header>
    <div>
      <h1>AD Radar — Auditoria Defensiva</h1>
      <div class="meta">
        Domínio: <strong>$domainSafe</strong> &nbsp;|&nbsp;
        Coleta atual (UTC): <strong>$currentUtcSafe</strong> &nbsp;|&nbsp;
        Coleta anterior (UTC): <strong>$prevUtcSafe</strong> &nbsp;|&nbsp;
        Identidade: <strong>$identitySafe</strong>
      </div>
    </div>
    <div>
      <span class="badge $modeBadgeClass">$modeLabel</span>
    </div>
  </header>

  <div class="summary-banner $(if ($ComparisonResult.HasIncompleteData) { 'has-incomplete' })">
    <div class="summary-title">Resumo desde a coleta anterior</div>
    <div class="summary-text">$summarySafe</div>
  </div>

  <div class="kpi-grid">
    <div class="kpi-card">
      <div class="kpi-label">Contas Inativas (&gt; $threshold dias)</div>
      <div class="kpi-value">$inactiveCount</div>
      <div class="kpi-sub">Habilitadas com último logon antigo</div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Sem Logon Registrado</div>
      <div class="kpi-value">$neverLogonCount</div>
      <div class="kpi-sub">Criadas há mais de $threshold dias ($recentIgnoredCount recém-criadas ignoradas)</div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Grupos Privilegiados</div>
      <div class="kpi-value">$groupKpiValue</div>
      <div class="kpi-sub">Membros diretos comparados por SID</div>
    </div>
    <div class="kpi-card">
      <div class="kpi-label">Senhas sem Expiração</div>
      <div class="kpi-value">$pneAlertsCount</div>
      <div class="kpi-sub">Alertas ativos ($pneApprovedCount exceções vigentes)</div>
    </div>
  </div>

  <h2>Escopo e Limitações da Coleta</h2>
  <div class="panel">
    <ul class="scope-list">
      <li><strong>Execução somente leitura:</strong> utiliza apenas consultas defensivas com a identidade já autenticada, sem solicitar senhas ou alterar contas, grupos, políticas ou permissões.</li>
      <li><strong>Último logon aproximado:</strong> o atributo coletado (<code>LastLogonDate</code> / <code>lastLogonTimestamp</code>) é replicado entre Controladores de Domínio com atraso aproximado de <strong>9 a 14 dias</strong>. Contas sem logon registrado só são sinalizadas se a data de criação (<code>whenCreated</code>) for superior ao limite configurado ($threshold dias).</li>
      <li><strong>Grupos privilegiados (membros diretos):</strong> este MVP cobre apenas <strong>membros diretos</strong> dos grupos monitorados (sem expansão recursiva de grupos aninhados) e compara membros por identificador estável (<code>ObjectSID</code> / <code>ObjectGUID</code>), evitando falsos positivos em renomeações.</li>
      <li><strong>Dados incompletos:</strong> se a consulta de um grupo falhar ou o grupo estiver ausente em um dos snapshots, o relatório sinaliza <em>Dados incompletos</em> em vez de interpretar a ausência como remoção de membros.</li>
    </ul>
  </div>
"@)

    if ($ComparisonResult.UsersCollectionIncomplete -or @($ComparisonResult.CollectionErrors).Count -gt 0) {
        [void]$sb.AppendLine('  <div class="panel" style="border-color: var(--warn);">')
        [void]$sb.AppendLine('    <span class="badge badge-warn">Aviso de Coleta Incompleta</span>')
        [void]$sb.AppendLine('    <ul class="scope-list">')
        foreach ($err in @($ComparisonResult.CollectionErrors)) {
            $errSafe = ConvertTo-HtmlSafeText $err
            [void]$sb.AppendLine("      <li>$errSafe</li>")
        }
        [void]$sb.AppendLine('    </ul>')
        [void]$sb.AppendLine('  </div>')
    }

    # Secao Grupos Privilegiados
    [void]$sb.AppendLine('  <h2>Grupos Privilegiados (Membros Diretos)</h2>')
    [void]$sb.AppendLine('  <div class="panel">')
    if (@($ComparisonResult.GroupDiffs).Count -eq 0) {
        [void]$sb.AppendLine('    <p class="empty-state">Nenhum grupo privilegiado configurado.</p>')
    }
    else {
        [void]$sb.AppendLine('    <table>')
        [void]$sb.AppendLine('      <thead><tr><th>Grupo</th><th>Status</th><th>Anterior</th><th>Atual</th><th>Entradas / Saídas / Observações</th></tr></thead>')
        [void]$sb.AppendLine('      <tbody>')
        foreach ($gd in $ComparisonResult.GroupDiffs) {
            $gNameSafe = ConvertTo-HtmlSafeText $gd.GroupName
            $prevCnt = if ($null -ne $gd.PreviousCount) { $gd.PreviousCount } else { "—" }
            $currCnt = if ($null -ne $gd.CurrentCount) { $gd.CurrentCount } else { "—" }

            $statusBadge = switch ($gd.DiffStatus) {
                "Alterado"          { '<span class="badge badge-warn">Alterado</span>' }
                "Dados incompletos" { '<span class="badge badge-danger">Dados incompletos</span>' }
                "Primeira coleta"   { '<span class="badge badge-info">Primeira coleta</span>' }
                default             { '<span class="badge badge-ok">Sem alterações</span>' }
            }

            $detailsHtml = ""
            if ($gd.HasIncompleteData) {
                $reasonSafe = ConvertTo-HtmlSafeText $gd.IncompleteReason
                $detailsHtml = "<span style=`"color: var(--warn);`">$reasonSafe</span>"
            }
            elseif ($gd.DiffStatus -eq "Primeira coleta") {
                $detailsHtml = '<span class="meta">Snapshot inicial registrado como linha de base.</span>'
            }
            else {
                $parts = New-Object System.Collections.Generic.List[string]
                foreach ($am in @($gd.AddedMembers)) {
                    $samSafe = ConvertTo-HtmlSafeText $am.SamAccountName
                    $sidSafe = ConvertTo-HtmlSafeText $am.ObjectSID
                    $parts.Add("<span class=`"member-pill member-add`">+ $samSafe ($sidSafe)</span>")
                }
                foreach ($rm in @($gd.RemovedMembers)) {
                    $samSafe = ConvertTo-HtmlSafeText $rm.SamAccountName
                    $sidSafe = ConvertTo-HtmlSafeText $rm.ObjectSID
                    $parts.Add("<span class=`"member-pill member-rem`">- $samSafe ($sidSafe)</span>")
                }
                if ($parts.Count -eq 0) {
                    $detailsHtml = '<span class="meta">Nenhuma mudança de composição.</span>'
                }
                else {
                    $detailsHtml = $parts -join " "
                }
            }

            [void]$sb.AppendLine("        <tr><td><strong>$gNameSafe</strong></td><td>$statusBadge</td><td>$prevCnt</td><td>$currCnt</td><td>$detailsHtml</td></tr>")
        }
        [void]$sb.AppendLine('      </tbody>')
        [void]$sb.AppendLine('    </table>')
    }
    [void]$sb.AppendLine('  </div>')

    # Secao Contas Inativas e Sem Logon
    [void]$sb.AppendLine("  <h2>Contas Habilitadas Inativas (&gt; $threshold dias) e Sem Logon Registrado</h2>")
    [void]$sb.AppendLine('  <div class="panel">')
    if ($ComparisonResult.UsersCollectionIncomplete) {
        [void]$sb.AppendLine('    <p class="badge badge-danger">Dados incompletos: falha na coleta de usuários.</p>')
    }
    elseif ($inactiveCount -eq 0 -and $neverLogonCount -eq 0) {
        [void]$sb.AppendLine('    <p class="empty-state">Nenhuma conta habilitada inativa ou sem logon antigo encontrada.</p>')
    }
    else {
        if ($inactiveCount -gt 0) {
            [void]$sb.AppendLine('    <h3>Contas Inativas (com último logon registrado)</h3>')
            [void]$sb.AppendLine('    <table>')
            [void]$sb.AppendLine('      <thead><tr><th>SamAccountName</th><th>Nome de Exibição</th><th>Último Logon (UTC)</th><th>Dias Inativa</th><th>Criação (UTC)</th></tr></thead>')
            [void]$sb.AppendLine('      <tbody>')
            foreach ($acc in $ComparisonResult.InactiveAccounts) {
                $samSafe = ConvertTo-HtmlSafeText $acc.SamAccountName
                $dispSafe = ConvertTo-HtmlSafeText $acc.DisplayName
                $llSafe = ConvertTo-HtmlSafeText $acc.LastLogonDateUtc
                $wcSafe = ConvertTo-HtmlSafeText $acc.WhenCreatedUtc
                $days = [int]$acc.DaysInactive
                [void]$sb.AppendLine("        <tr><td><code>$samSafe</code></td><td>$dispSafe</td><td>$llSafe</td><td><span class=`"badge badge-warn`">$days dias</span></td><td>$wcSafe</td></tr>")
            }
            [void]$sb.AppendLine('      </tbody>')
            [void]$sb.AppendLine('    </table>')
        }

        if ($neverLogonCount -gt 0) {
            [void]$sb.AppendLine('    <h3>Contas Sem Logon Registrado (criadas há mais de ' + $threshold + ' dias)</h3>')
            [void]$sb.AppendLine('    <table>')
            [void]$sb.AppendLine('      <thead><tr><th>SamAccountName</th><th>Nome de Exibição</th><th>Status</th><th>Criação (UTC)</th><th>Dias desde Criação</th></tr></thead>')
            [void]$sb.AppendLine('      <tbody>')
            foreach ($acc in $ComparisonResult.NeverLoggedOnAccounts) {
                $samSafe = ConvertTo-HtmlSafeText $acc.SamAccountName
                $dispSafe = ConvertTo-HtmlSafeText $acc.DisplayName
                $wcSafe = ConvertTo-HtmlSafeText $acc.WhenCreatedUtc
                $daysCreated = if ($null -ne $acc.DaysSinceCreated) { "$($acc.DaysSinceCreated) dias" } else { "—" }
                [void]$sb.AppendLine("        <tr><td><code>$samSafe</code></td><td>$dispSafe</td><td><span class=`"badge badge-danger`">Sem logon registrado</span></td><td>$wcSafe</td><td>$daysCreated</td></tr>")
            }
            [void]$sb.AppendLine('      </tbody>')
            [void]$sb.AppendLine('    </table>')
        }
    }
    if ($recentIgnoredCount -gt 0) {
        [void]$sb.AppendLine("    <p class=`"meta`" style=`"margin-top: 12px;`">Nota: <strong>$recentIgnoredCount</strong> conta(s) sem logon foram criadas nos últimos $threshold dias e não foram sinalizadas como antigas.</p>")
    }
    [void]$sb.AppendLine('  </div>')

    # Secao Senhas sem Expiracao
    [void]$sb.AppendLine('  <h2>Senhas sem Expiração (PasswordNeverExpires)</h2>')
    [void]$sb.AppendLine('  <div class="panel">')
    [void]$sb.AppendLine('    <h3>Alertas Ativos (Sem exceção ou com exceção vencida)</h3>')
    if ($pneAlertsCount -eq 0) {
        [void]$sb.AppendLine('    <p class="empty-state">Nenhum alerta ativo de senha sem expiração.</p>')
    }
    else {
        [void]$sb.AppendLine('    <table>')
        [void]$sb.AppendLine('      <thead><tr><th>SamAccountName</th><th>Nome de Exibição</th><th>Tipo de Alerta</th><th>Detalhes</th></tr></thead>')
        [void]$sb.AppendLine('      <tbody>')
        foreach ($pa in $ComparisonResult.PasswordNeverExpiresAlerts) {
            $samSafe = ConvertTo-HtmlSafeText $pa.SamAccountName
            $dispSafe = ConvertTo-HtmlSafeText $pa.DisplayName
            $typeSafe = ConvertTo-HtmlSafeText $pa.AlertType
            $badgeCls = if ($pa.AlertType -eq "Exceção vencida") { "badge-danger" } else { "badge-warn" }
            $detailText = if ($pa.AlertType -eq "Exceção vencida") {
                "Vencida em $(ConvertTo-HtmlSafeText $pa.ExpiresAt) — $(ConvertTo-HtmlSafeText $pa.Reason)"
            } else {
                "Nenhuma exceção aprovada encontrada no arquivo de configuração."
            }
            [void]$sb.AppendLine("        <tr><td><code>$samSafe</code></td><td>$dispSafe</td><td><span class=`"badge $badgeCls`">$typeSafe</span></td><td>$detailText</td></tr>")
        }
        [void]$sb.AppendLine('      </tbody>')
        [void]$sb.AppendLine('    </table>')
    }

    [void]$sb.AppendLine('    <h3>Exceções Aprovadas Vigentes</h3>')
    if ($pneApprovedCount -eq 0) {
        [void]$sb.AppendLine('    <p class="empty-state">Nenhuma exceção vigente aplicada.</p>')
    }
    else {
        [void]$sb.AppendLine('    <table>')
        [void]$sb.AppendLine('      <thead><tr><th>SamAccountName</th><th>Nome de Exibição</th><th>Validade</th><th>Aprovador</th><th>Justificativa</th></tr></thead>')
        [void]$sb.AppendLine('      <tbody>')
        foreach ($ex in $ComparisonResult.ApprovedPasswordExceptions) {
            $samSafe = ConvertTo-HtmlSafeText $ex.SamAccountName
            $dispSafe = ConvertTo-HtmlSafeText $ex.DisplayName
            $expSafe = ConvertTo-HtmlSafeText $ex.ExpiresAt
            $appSafe = ConvertTo-HtmlSafeText $ex.ApprovedBy
            $reaSafe = ConvertTo-HtmlSafeText $ex.Reason
            [void]$sb.AppendLine("        <tr><td><code>$samSafe</code></td><td>$dispSafe</td><td><span class=`"badge badge-ok`">$expSafe</span></td><td>$appSafe</td><td>$reaSafe</td></tr>")
        }
        [void]$sb.AppendLine('      </tbody>')
        [void]$sb.AppendLine('    </table>')
    }
    [void]$sb.AppendLine('  </div>')

    [void]$sb.AppendLine(@"
  <footer>
    Gerado por <strong>AD Radar</strong> (PowerShell) &bull; Relatório offline auto-contido &bull; UTC: $(ConvertTo-HtmlSafeText $ComparisonResult.GeneratedAtUtc)
  </footer>
</div>
</body>
</html>
"@)

    return $sb.ToString()
}

function Save-ADRadarHtmlReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$HtmlContent,

        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $parentDir = Split-Path -Path $Path -Parent
    if ($parentDir -and -not (Test-Path -Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $HtmlContent, $utf8NoBom)
}
