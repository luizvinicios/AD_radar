# AD Radar

Ferramenta em **PowerShell** para auditoria defensiva e **somente leitura** do Active Directory local.  
O diferencial do AD Radar é comparar duas coletas (snapshots em UTC) e gerar um **relatório HTML offline** destacando o que mudou desde a coleta anterior e o que exige atenção.

---

## O que o MVP verifica

1. **Contas habilitadas inativas e sem logon registrado**
   - Lista contas habilitadas com último logon superior ao limite configurável (padrão: **90 dias**).
   - Separa claramente **"Sem logon registrado"** de **"Inativa"**.
   - Utiliza a data de criação (`whenCreated`) para **não sinalizar contas recém-criadas** (dentro do limite configurado) como antigas.
   - Documenta no relatório que `LastLogonDate` (`lastLogonTimestamp`) é um dado **aproximado**, replicado entre Controladores de Domínio com atraso típico de 9 a 14 dias.

2. **Mudanças em grupos privilegiados (membros diretos)**
   - Compara a composição de grupos configuráveis (ex.: `Domain Admins`, `Enterprise Admins`, `Schema Admins`, `Administrators`, `Account Operators`, `Backup Operators`) entre dois snapshots armazenados em **UTC**.
   - Compara membros por **identificadores estáveis** (`ObjectSID` / `ObjectGUID`), evitando falsos positivos caso `SamAccountName` ou `Name` sejam alterados.
   - Quando não há snapshot anterior, exibe **"Primeira coleta"** (em vez de "0 mudanças").
   - Se a consulta de um grupo falhar ou o grupo não tiver sido coletado, sinaliza **"Dados incompletos"** em vez de interpretar a ausência como remoção de membros.
   - **Escopo do MVP:** cobre apenas **membros diretos** dos grupos monitorados (não expande grupos aninhados recursivamente).

3. **Senhas sem expiração (`PasswordNeverExpires`)**
   - Lista contas habilitadas com `PasswordNeverExpires` ativo.
   - Permite registrar exceções aprovadas em arquivo JSON com **justificativa**, **aprovador** e **data de validade**.
   - Exceções vencidas voltam a aparecer automaticamente como **alerta ativo**.

---

## Modos de execução

### 1. Modo Demo (sem domínio, sem RSAT e sem credenciais)

Executa imediatamente usando dois snapshots JSON fictícios (`examples/snapshots/`) e exceções de exemplo (`config/exceptions.example.json`):

```powershell
.\Invoke-ADRadar.ps1 -Mode Demo
```

O relatório será gerado em `output/reports/ad-radar-demo.html`.  
Um exemplo pré-gerado também está disponível em [`docs/sample-report.html`](docs/sample-report.html).

### 2. Coleta Real (Windows com módulo RSAT ActiveDirectory)

Utiliza a identidade já autenticada no Windows e apenas consultas de leitura (`Get-ADDomain`, `Get-ADUser`, `Get-ADGroup`, `Get-ADGroupMember`):

```powershell
.\Invoke-ADRadar.ps1 -Mode Real
```

Opcionalmente, ajuste o limite de inatividade na linha de comando:

```powershell
.\Invoke-ADRadar.ps1 -Mode Real -InactiveDaysThreshold 60
```

> **Garantias operacionais:** o script não solicita senhas, não exige privilégios de Domain Admin e não altera contas, grupos, políticas ou permissões.

---

## Configuração

- **Configuração geral:** copie [`config/radar.config.example.json`](config/radar.config.example.json) para `config/radar.config.json` (ignorado pelo Git) para personalizar `InactiveDaysThreshold` e `PrivilegedGroups`.
- **Exceções de senha:** copie [`config/exceptions.example.json`](config/exceptions.example.json) para `config/exceptions.json` (ignorado pelo Git) e cadastre exceções aprovadas com `Reason`, `ApprovedBy` e `ExpiresAt` (`YYYY-MM-DD`).

---

## Estrutura do projeto

```text
AD-Radar/
├── Invoke-ADRadar.ps1              # Ponto de entrada (-Mode Demo | Real)
├── config/
│   ├── radar.config.example.json   # Exemplo de configuração (thresholds e grupos)
│   └── exceptions.example.json     # Exemplo fictício de exceções aprovadas
├── docs/
│   └── sample-report.html          # Relatório HTML offline gerado no modo Demo
├── examples/
│   └── snapshots/
│       ├── snapshot-previous.json  # Snapshot fictício anterior (UTC)
│       └── snapshot-current.json   # Snapshot fictício atual (UTC)
├── src/
│   ├── Collector.ps1               # Coleta somente leitura via RSAT ActiveDirectory
│   ├── Comparator.ps1              # Motor de comparação e regras de auditoria
│   └── Reporter.ps1                # Gerador de relatório HTML offline com escape XSS
└── tests/
    └── ADRadar.Tests.ps1           # Testes automatizados Pester
```

Snapshots e relatórios reais são gravados em `output/` (ignorado pelo `.gitignore`). Apenas exemplos fictícios entram no repositório.

---

## Testes automatizados (Pester)

Execute os testes unitários e de integração offline com:

```powershell
Invoke-Pester -Path .\tests
```

Os testes validam:
- Diferenças entre snapshots (entradas/saídas em grupos privilegiados usando `ObjectSID`, mesmo com renomeação de `SamAccountName`);
- Tratamento de **primeira coleta**;
- Tratamento de **coleta incompleta** (falha de grupo não gera falsas remoções);
- Separação entre **conta inativa**, **sem logon registrado** e **conta recém-criada** (ignorada via `whenCreated`);
- **Exceções vencidas** voltando como alerta e escape seguro de HTML (`HtmlEncode`).

---

## Segurança e privacidade

- O relatório HTML funciona **100% offline**, sem dependências de CDN ou scripts externos.
- Todos os nomes, atributos e mensagens oriundos do AD são tratados como texto e escapados no HTML via `[System.Net.WebUtility]::HtmlEncode`.
- Snapshots reais, relatórios reais e configurações locais (`output/`, `config/exceptions.json`, `config/radar.config.json`) estão listados no `.gitignore`.

## Licença

Distribuído sob a licença [MIT](LICENSE).
