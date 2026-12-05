#Requires -Version 7.2
<#
    M365TenantSwitcher
    Switch between Microsoft 365 / Azure tenants safely from one PowerShell 7 window.

    Design rules:
      - One tenant at a time. Connecting to a new tenant disconnects the old one first.
      - Always verify. After every sign-in, the connected tenant ID / domains are checked
        against the config. A mismatch disconnects that service immediately.
      - Never store secrets. Sign-in is interactive MFA through each module's own
        token cache. The config holds only names, domains, tenant IDs and admin UPNs.
      - Always visible. The prompt shows which tenant you're in and how long is left.
      - Then get out of the way. After connecting you're at a normal prompt using the
        standard Microsoft cmdlets.
#>

Set-StrictMode -Version Latest

$script:Session = $null
$script:OriginalPrompt = $null

$script:ServiceModules = [ordered]@{
    Graph      = 'Microsoft.Graph.Authentication'
    Exchange   = 'ExchangeOnlineManagement'
    Azure      = 'Az.Accounts'
    Teams      = 'MicrosoftTeams'
    SharePoint = 'Microsoft.Online.SharePoint.PowerShell'
}

# ============================================================================
#  Config
# ============================================================================

function Get-MtsConfigPath {
    <#
    .SYNOPSIS
        Returns the path of the tenant config file.
    .DESCRIPTION
        Uses $env:MTS_CONFIG if set, otherwise ~/.m365-tenant-switcher/tenants.json.
        The config lives outside the repository on purpose, so real tenant details
        can't be committed by accident.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()
    if ($env:MTS_CONFIG) { return $env:MTS_CONFIG }
    Join-Path -Path $HOME -ChildPath '.m365-tenant-switcher/tenants.json'
}

function New-MtsConfig {
    <#
    .SYNOPSIS
        Creates your personal tenant config from the example template.
    .EXAMPLE
        New-MtsConfig
        Creates ~/.m365-tenant-switcher/tenants.json with fictional demo tenants to edit.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param([switch]$Force)

    $path    = Get-MtsConfigPath
    $example = Join-Path -Path $PSScriptRoot -ChildPath 'tenants.example.json'
    if ((Test-Path -Path $path) -and -not $Force) {
        Write-Warning "Config already exists: $path (use -Force to overwrite)"
        return
    }
    if ($PSCmdlet.ShouldProcess($path, 'Create tenant config from example')) {
        New-Item -ItemType Directory -Path (Split-Path -Path $path -Parent) -Force | Out-Null
        Copy-Item -Path $example -Destination $path -Force
        Write-Host "Created $path. Edit it to add your tenants." -ForegroundColor Green
    }
}

function Import-MtsConfig {
    [CmdletBinding()]
    param([string]$Path = (Get-MtsConfigPath))
    if (-not (Test-Path -Path $Path)) {
        throw "No tenant config at '$Path'. Run New-MtsConfig to create one."
    }
    $cfg = Get-Content -Path $Path -Raw | ConvertFrom-Json -Depth 10
    if (-not $cfg.PSObject.Properties['tenants'] -or -not $cfg.tenants) { throw "Config '$Path' has no tenants." }
    foreach ($t in $cfg.tenants) {
        foreach ($field in 'name', 'abbreviation', 'primaryDomain') {
            if (-not $t.PSObject.Properties[$field] -or [string]::IsNullOrWhiteSpace($t.$field)) {
                throw "A tenant in '$Path' is missing required field '$field'."
            }
        }
    }
    $cfg
}

function Get-MtsSetting {
    param($Config, [string]$Name, $Default)
    if ($Config.PSObject.Properties['defaults'] -and $Config.defaults.PSObject.Properties[$Name]) {
        return $Config.defaults.$Name
    }
    $Default
}

function Get-MtsTenant {
    <#
    .SYNOPSIS
        Lists or searches tenants in your config.
    .EXAMPLE
        Get-MtsTenant
    .EXAMPLE
        Get-MtsTenant fab
        Finds tenants whose name, abbreviation or domain contains "fab".
    #>
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Search)

    $tenants = (Import-MtsConfig).tenants
    if ($Search) {
        $tenants = $tenants | Where-Object {
            $_.name -like "*$Search*" -or $_.abbreviation -like "*$Search*" -or $_.primaryDomain -like "*$Search*"
        }
    }
    $tenants | Select-Object -Property name, abbreviation, primaryDomain, tenantId, adminUpn
}

function Resolve-MtsTenant {
    <#
        Picks exactly one tenant: exact abbreviation, then exact name, then exact
        domain, then a unique partial match. Ambiguity is an error, never a guess.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Identity,
        [Parameter(Mandatory)][object[]]$Tenants
    )

    foreach ($field in 'abbreviation', 'name', 'primaryDomain') {
        $exact = @($Tenants | Where-Object { $_.$field -eq $Identity })
        if ($exact.Count -eq 1) { return $exact[0] }
    }
    $partial = @($Tenants | Where-Object {
        $_.name -like "*$Identity*" -or $_.abbreviation -like "*$Identity*" -or $_.primaryDomain -like "*$Identity*"
    })
    if ($partial.Count -eq 1) { return $partial[0] }
    if ($partial.Count -eq 0) { throw "No tenant matches '$Identity'. Run Get-MtsTenant to list them." }
    $names = ($partial | ForEach-Object { "$($_.abbreviation) ($($_.name))" }) -join ', '
    throw "'$Identity' matches $($partial.Count) tenants: $names. Be more specific."
}

# ============================================================================
#  Verification
# ============================================================================

function Test-MtsTenantMatch {
    <#
        True when the connected tenant is the expected one. If the config has a
        tenantId it must match exactly; otherwise the tenant's verified domains
        must include the configured primary domain.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)]$Expected,
        [string]$ActualTenantId,
        [string[]]$ActualDomains
    )
    $hasId = $Expected.PSObject.Properties['tenantId'] -and -not [string]::IsNullOrWhiteSpace($Expected.tenantId)
    if ($hasId) {
        return [bool]($ActualTenantId -and ($ActualTenantId.Trim() -eq $Expected.tenantId.Trim()))
    }
    [bool]($ActualDomains -and ($ActualDomains | Where-Object { $_ -eq $Expected.primaryDomain }))
}

function Get-MtsConnectedIdentity {
    # Returns @{ TenantId; Domains } for a connected service.
    param([string]$Service)
    switch ($Service) {
        'Graph' {
            $ctx = Get-MgContext
            $org = Get-MgOrganization -ErrorAction SilentlyContinue | Select-Object -First 1
            $domains = if ($org) { @($org.VerifiedDomains | ForEach-Object { "$($_.Name)" }) } else { @() }
            @{ TenantId = if ($ctx) { "$($ctx.TenantId)" } else { $null }; Domains = $domains }
        }
        'Exchange' {
            $conn = Get-ConnectionInformation | Where-Object { $_.State -eq 'Connected' } | Select-Object -First 1
            @{ TenantId = if ($conn) { "$($conn.TenantID)" } else { $null }; Domains = @(Get-AcceptedDomain | ForEach-Object { "$($_.DomainName)" }) }
        }
        'Azure' {
            $ctx = Get-AzContext
            @{ TenantId = "$($ctx.Tenant.Id)"; Domains = @((Get-AzTenant -TenantId $ctx.Tenant.Id).Domains) }
        }
        'Teams' {
            $t = Get-CsTenant
            @{ TenantId = "$($t.TenantId)"; Domains = @($t.VerifiedDomains | ForEach-Object { "$($_.Name)" }) }
        }
        'SharePoint' {
            # Connect-SPOService targets one tenant's admin URL, so a successful
            # Get-SPOTenant proves the connection is to that tenant.
            $null = Get-SPOTenant
            @{ TenantId = $null; Domains = @('(admin URL)') }
        }
    }
}

# ============================================================================
#  Connect / disconnect
# ============================================================================

function Connect-MtsService {
    param([string]$Service, $Tenant, $Config)

    $hasId = $Tenant.PSObject.Properties['tenantId'] -and $Tenant.tenantId
    $tenantKey = if ($hasId) { $Tenant.tenantId } else { $Tenant.primaryDomain }
    $upn = if ($Tenant.PSObject.Properties['adminUpn']) { $Tenant.adminUpn } else { $null }

    switch ($Service) {
        'Graph' {
            $scopes = @(Get-MtsSetting -Config $Config -Name 'graphScopes' -Default @('User.Read.All', 'Organization.Read.All'))
            Connect-MgGraph -TenantId $tenantKey -Scopes $scopes -NoWelcome -ErrorAction Stop
        }
        'Exchange' {
            $p = @{ ShowBanner = $false; ErrorAction = 'Stop' }
            if ($Tenant.PSObject.Properties['delegated'] -and $Tenant.delegated) { $p.DelegatedOrganization = $Tenant.primaryDomain }
            elseif ($upn) { $p.UserPrincipalName = $upn }
            Connect-ExchangeOnline @p
        }
        'Azure' {
            Connect-AzAccount -Tenant $tenantKey -ErrorAction Stop | Out-Null
        }
        'Teams' {
            $p = @{ TenantId = $tenantKey; ErrorAction = 'Stop' }
            if ($upn) { $p.AccountId = $upn }
            Connect-MicrosoftTeams @p | Out-Null
        }
        'SharePoint' {
            if (-not ($Tenant.PSObject.Properties['spoAdminUrl'] -and $Tenant.spoAdminUrl)) {
                throw "Tenant '$($Tenant.abbreviation)' has no spoAdminUrl in the config."
            }
            if (-not (Get-Command -Name Connect-SPOService -ErrorAction SilentlyContinue)) {
                # The SPO module is built for Windows PowerShell; load it through the compatibility layer.
                Import-Module -Name Microsoft.Online.SharePoint.PowerShell -UseWindowsPowerShell -WarningAction SilentlyContinue
            }
            Connect-SPOService -Url $Tenant.spoAdminUrl -ErrorAction Stop
        }
    }
}

function Disconnect-MtsService {
    param([string]$Service)
    try {
        switch ($Service) {
            'Graph'      { Disconnect-MgGraph -ErrorAction Stop | Out-Null }
            'Exchange'   { Disconnect-ExchangeOnline -Confirm:$false -ErrorAction Stop }
            'Azure'      { Disconnect-AzAccount -ErrorAction Stop | Out-Null }
            'Teams'      { Disconnect-MicrosoftTeams -ErrorAction Stop }
            'SharePoint' { Disconnect-SPOService -ErrorAction Stop }
        }
    }
    catch { Write-Verbose "Disconnect $Service : $($_.Exception.Message)" }
}

function Connect-MtsTenant {
    <#
    .SYNOPSIS
        Signs in to one tenant's services with MFA, verifies the tenant, then
        leaves you at a normal prompt.
    .PARAMETER Tenant
        Abbreviation, name or domain from your config (partial is fine if unique).
    .PARAMETER Service
        Graph, Exchange, Azure, Teams, SharePoint. Default: Graph, Exchange.
    .PARAMETER TimeoutMinutes
        Session length before automatic disconnect. Default from config, else 30.
    .EXAMPLE
        Connect-MtsTenant CON
    .EXAMPLE
        Connect-MtsTenant fabrikam -Service Graph, Azure
    .EXAMPLE
        Connect-MtsTenant CON -WhatIf
        Shows what would happen without signing in.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Tenant,
        [ValidateSet('Graph', 'Exchange', 'Azure', 'Teams', 'SharePoint')]
        [string[]]$Service = @('Graph', 'Exchange'),
        [ValidateRange(5, 480)][int]$TimeoutMinutes
    )

    $cfg = Import-MtsConfig
    $t   = Resolve-MtsTenant -Identity $Tenant -Tenants $cfg.tenants
    if (-not $PSBoundParameters.ContainsKey('TimeoutMinutes')) {
        $TimeoutMinutes = [int](Get-MtsSetting -Config $cfg -Name 'timeoutMinutes' -Default 30)
    }

    # Check modules up front so we don't half-connect.
    $missing = foreach ($s in $Service) {
        if (-not (Get-Module -ListAvailable -Name $script:ServiceModules[$s])) { $script:ServiceModules[$s] }
    }
    if ($missing) {
        $msg = "Missing module(s): $($missing -join ', '). Install with: Install-PSResource $($missing -join ', ') -Scope CurrentUser"
        if ($WhatIfPreference) { Write-Warning $msg } else { throw $msg }
    }

    if ($script:Session -and -not $WhatIfPreference) {
        Write-Host "Disconnecting from $($script:Session.Tenant.abbreviation) first (one tenant at a time)." -ForegroundColor Yellow
        Disconnect-MtsTenant
    }

    Write-Host "`nTenant : $($t.name) [$($t.abbreviation)]  $($t.primaryDomain)" -ForegroundColor Cyan
    $connected = [System.Collections.Generic.List[string]]::new()

    foreach ($s in $Service) {
        if (-not $PSCmdlet.ShouldProcess("$($t.name) ($($t.primaryDomain))", "Sign in to $s")) { continue }
        try {
            Write-Host "  $s : signing in..." -NoNewline
            Connect-MtsService -Service $s -Tenant $t -Config $cfg
            $id = Get-MtsConnectedIdentity -Service $s
            if ($s -ne 'SharePoint' -and -not (Test-MtsTenantMatch -Expected $t -ActualTenantId $id.TenantId -ActualDomains $id.Domains)) {
                Disconnect-MtsService -Service $s
                Write-Host ' WRONG TENANT' -ForegroundColor Red
                Write-Warning "$s signed in to tenant '$($id.TenantId)', not $($t.abbreviation). Disconnected. Check the account you picked at sign-in."
                continue
            }
            $connected.Add($s)
            Write-Host ' verified' -ForegroundColor Green
        }
        catch {
            Write-Host ' failed' -ForegroundColor Red
            Write-Warning "$s : $($_.Exception.Message)"
        }
    }

    if ($WhatIfPreference -or $connected.Count -eq 0) { return }

    $now = Get-Date
    $script:Session = [pscustomobject]@{
        Tenant   = $t
        Services = $connected
        Started  = $now
        Expires  = $now.AddMinutes($TimeoutMinutes)
    }
    Set-MtsPrompt
    Write-Host "`nConnected: $($connected -join ', '). Session ends in $TimeoutMinutes min (Add-MtsSessionTime to extend)." -ForegroundColor Green
    Write-Host 'Use the standard cmdlets now: Get-MgUser, Get-Mailbox, Get-AzResource ...' -ForegroundColor DarkGray
}

function Disconnect-MtsTenant {
    <#
    .SYNOPSIS
        Signs out of every service in the current session and restores your prompt.
    #>
    [CmdletBinding()]
    param()
    if (-not $script:Session) { Write-Host 'No active tenant session.'; return }
    foreach ($s in $script:Session.Services) { Disconnect-MtsService -Service $s }
    Write-Host "Disconnected from $($script:Session.Tenant.abbreviation)." -ForegroundColor Yellow
    $script:Session = $null
    Restore-MtsPrompt
}

# ============================================================================
#  Session timer
# ============================================================================

function Get-MtsRemainingMinutes {
    [OutputType([int])]
    param([datetime]$Expires, [datetime]$Now = (Get-Date))
    [int][math]::Ceiling(($Expires - $Now).TotalMinutes)
}

function Get-MtsSession {
    <#
    .SYNOPSIS
        Shows the current tenant, services and time remaining.
    #>
    [CmdletBinding()]
    param()
    if (-not $script:Session) { Write-Host 'No active tenant session.'; return }
    [pscustomobject]@{
        Tenant           = "$($script:Session.Tenant.name) [$($script:Session.Tenant.abbreviation)]"
        Domain           = $script:Session.Tenant.primaryDomain
        Services         = $script:Session.Services -join ', '
        Started          = $script:Session.Started
        Expires          = $script:Session.Expires
        MinutesRemaining = Get-MtsRemainingMinutes -Expires $script:Session.Expires
    }
}

function Add-MtsSessionTime {
    <#
    .SYNOPSIS
        Extends the current session. Default: 10 minutes.
    .EXAMPLE
        Add-MtsSessionTime
    #>
    [CmdletBinding()]
    param([ValidateRange(1, 120)][int]$Minutes = 10)
    if (-not $script:Session) { Write-Host 'No active tenant session.'; return }
    $base = @((Get-Date), $script:Session.Expires) | Sort-Object -Descending | Select-Object -First 1
    $script:Session.Expires = $base.AddMinutes($Minutes)
    Write-Host "Extended. $(Get-MtsRemainingMinutes -Expires $script:Session.Expires) min remaining." -ForegroundColor Green
}

# ============================================================================
#  Prompt tag
# ============================================================================

function Write-MtsPromptTag {
    <#
        Called by the prompt. Shows [ABBR 27m] and auto-disconnects when time is up.
    #>
    [CmdletBinding()]
    param()
    if (-not $script:Session) { return }
    $left = Get-MtsRemainingMinutes -Expires $script:Session.Expires
    if ($left -le 0) {
        Write-Warning "Session for $($script:Session.Tenant.abbreviation) expired. Disconnecting."
        Disconnect-MtsTenant
        return
    }
    $color = if ($left -le 5) { 'Yellow' } else { 'Cyan' }
    Write-Host "[$($script:Session.Tenant.abbreviation) ${left}m] " -NoNewline -ForegroundColor $color
}

function Set-MtsPrompt {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Wrapping the user prompt is the purpose of this function.')]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Only changes the prompt display.')]
    [CmdletBinding()]
    param()
    if ($script:OriginalPrompt) { return }
    $script:OriginalPrompt = $function:global:prompt
    $orig = $script:OriginalPrompt
    $function:global:prompt = { Write-MtsPromptTag; & $orig }.GetNewClosure()
}

function Restore-MtsPrompt {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Restores the user prompt saved by Set-MtsPrompt.')]
    [CmdletBinding()]
    param()
    if ($script:OriginalPrompt) {
        $function:global:prompt = $script:OriginalPrompt
        $script:OriginalPrompt = $null
    }
}

# ============================================================================
#  Interactive menu
# ============================================================================

function Show-MtsMenu {
    <#
    .SYNOPSIS
        Interactive picker: search a tenant, choose services, connect.
    .EXAMPLE
        mts
    #>
    [CmdletBinding()]
    param()
    $tenants = @((Import-MtsConfig).tenants)
    Write-Host "`nM365 Tenant Switcher" -ForegroundColor Cyan
    if ($script:Session) { Write-Host "Current: $($script:Session.Tenant.abbreviation) ($(Get-MtsRemainingMinutes -Expires $script:Session.Expires)m left)" -ForegroundColor DarkGray }

    $search = Read-Host 'Search tenant (name / abbreviation / domain, Enter for all)'
    $found  = @($tenants | Where-Object {
        -not $search -or $_.name -like "*$search*" -or $_.abbreviation -like "*$search*" -or $_.primaryDomain -like "*$search*"
    })
    if (-not $found) { Write-Host 'No matches.' -ForegroundColor Yellow; return }

    for ($i = 0; $i -lt $found.Count; $i++) {
        Write-Host ('  {0,2}) {1,-6} {2}  ({3})' -f ($i + 1), $found[$i].abbreviation, $found[$i].name, $found[$i].primaryDomain)
    }
    $pick = if ($found.Count -eq 1) { 1 } else { [int](Read-Host 'Number') }
    if ($pick -lt 1 -or $pick -gt $found.Count) { Write-Host 'Cancelled.'; return }

    $names = @($script:ServiceModules.Keys)
    for ($i = 0; $i -lt $names.Count; $i++) { Write-Host ('  {0}) {1}' -f ($i + 1), $names[$i]) }
    $raw = Read-Host 'Services, comma-separated (Enter = 1,2 Graph + Exchange)'
    $svc = if ($raw) { $raw -split ',' | ForEach-Object { $names[[int]$_.Trim() - 1] } } else { @('Graph', 'Exchange') }

    Connect-MtsTenant -Tenant $found[$pick - 1].abbreviation -Service $svc
}

Set-Alias -Name mts -Value Show-MtsMenu

Export-ModuleMember -Function Get-MtsConfigPath, New-MtsConfig, Get-MtsTenant, Connect-MtsTenant, Disconnect-MtsTenant,
    Get-MtsSession, Add-MtsSessionTime, Show-MtsMenu, Write-MtsPromptTag -Alias mts
