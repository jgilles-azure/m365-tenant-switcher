# 🔀 M365 Tenant Switcher

[![CI](https://github.com/jgilles-azure/m365-tenant-switcher/actions/workflows/ci.yml/badge.svg)](https://github.com/jgilles-azure/m365-tenant-switcher/actions/workflows/ci.yml)
![PowerShell 7.2+](https://img.shields.io/badge/PowerShell-7.2%2B-5391FE?style=flat-square&logo=powershell&logoColor=white)
![No stored credentials](https://img.shields.io/badge/Credentials-never%20stored-2ea44f?style=flat-square)

A PowerShell 7 module for admins who work across **many Microsoft 365 / Azure tenants** every day. Pick a tenant, sign in with MFA, and it **verifies you landed in the right tenant**. Then it gets out of the way and leaves you at a normal prompt with the standard Microsoft cmdlets, while your prompt shows which tenant you're in and how long your session has left.

```text
PS> Connect-MtsTenant CON

Tenant : Contoso Ltd [CON]  contoso.onmicrosoft.com
  Graph : signing in... verified
  Exchange : signing in... verified

Connected: Graph, Exchange. Session ends in 30 min (Add-MtsSessionTime to extend).
Use the standard cmdlets now: Get-MgUser, Get-Mailbox, Get-AzResource ...

[CON 30m] PS> Get-Mailbox -ResultSize 5
```

## The problem it solves

Working across tenants means signing in over and over, and the scariest mistake in multi-tenant admin is **running a command in the wrong tenant**. This module:

| Risk | How it's handled |
|---|---|
| Wrong tenant | After every sign-in, the connected **tenant ID** (or verified domains) is checked against your config. On a mismatch that service is **disconnected immediately**. |
| Forgetting where you are | The prompt shows `[CON 27m]` the whole time and turns yellow in the last 5 minutes. |
| Sessions left open | Sessions **auto-disconnect** after 30 minutes by default. `Add-MtsSessionTime` extends by 10. |
| Two tenants at once | Connecting to a new tenant **disconnects the previous one first**. |
| Stored passwords | **None.** Sign-in is interactive MFA through each Microsoft module's own token cache. The config holds only names, domains, tenant IDs and admin UPNs. |
| Tenant data in Git | Your real config lives in your **home folder**, outside the repo. Only fictional demo tenants are committed, and a test enforces that. |

## Quick start

```powershell
git clone https://github.com/jgilles-azure/m365-tenant-switcher.git
Import-Module ./m365-tenant-switcher/src/M365TenantSwitcher

New-MtsConfig          # creates ~/.m365-tenant-switcher/tenants.json from the demo template
Get-MtsTenant          # lists Contoso, Fabrikam, Northwind (fictional)

Connect-MtsTenant CON -WhatIf     # dry run: shows what would happen, signs in to nothing
```

Edit `~/.m365-tenant-switcher/tenants.json` with your own tenants, then:

```powershell
Connect-MtsTenant CON                            # Graph + Exchange (default)
Connect-MtsTenant fabrikam -Service Graph, Azure  # partial names are fine if unique
mts                                               # interactive menu
```

## Commands

| Command | What it does |
|---|---|
| `Connect-MtsTenant <tenant> [-Service ...]` | Sign in with MFA, verify the tenant, start the session timer. Supports `-WhatIf`. |
| `Disconnect-MtsTenant` | Sign out of every service in the session and restore your prompt. |
| `Get-MtsSession` | Current tenant, services, and minutes remaining. |
| `Add-MtsSessionTime [-Minutes 10]` | Extend the session. |
| `Get-MtsTenant [search]` | List or search tenants in your config. |
| `Show-MtsMenu` / `mts` | Interactive picker: search, choose services, connect. |
| `New-MtsConfig` | Create your config from the demo template. |

Supported services: **Graph**, **Exchange** (Online), **Azure**, **Teams**, **SharePoint** (SPO admin).

## Config

```json
{
  "defaults": { "timeoutMinutes": 30, "graphScopes": ["User.Read.All", "Organization.Read.All"] },
  "tenants": [
    {
      "name": "Contoso Ltd",
      "abbreviation": "CON",
      "primaryDomain": "contoso.onmicrosoft.com",
      "tenantId": "",
      "adminUpn": "admin@contoso.onmicrosoft.com",
      "spoAdminUrl": "https://contoso-admin.sharepoint.com"
    }
  ]
}
```

- `name`, `abbreviation` and `primaryDomain` are required.
- Fill in **`tenantId`** for the strongest check: an exact ID match. Without it, the module checks that `primaryDomain` is one of the tenant's verified domains.
- `adminUpn` pre-fills the sign-in prompt (Exchange, Teams). It's an account name, not a secret.
- `"delegated": true` connects Exchange with `-DelegatedOrganization`, for partner (GDAP) access.
- Set `$env:MTS_CONFIG` to keep the file somewhere else.

## Requirements

- PowerShell **7.2+**
- Install only the modules for the services you use:

```powershell
Install-PSResource Microsoft.Graph.Authentication, Microsoft.Graph.Identity.DirectoryManagement, ExchangeOnlineManagement, Az.Accounts, MicrosoftTeams -Scope CurrentUser
# SharePoint (Windows only, loaded through the Windows PowerShell compatibility layer):
Install-PSResource Microsoft.Online.SharePoint.PowerShell -Scope CurrentUser
```

## Testing

The tenant-matching, verification, timer and config logic is covered by **Pester** tests that run in CI with no tenants and no Microsoft modules installed:

```powershell
Invoke-Pester ./tests -Output Detailed
```

## Limitations

- Sign-in is interactive (MFA) by design. There's no app-only or certificate auth.
- SharePoint is verified by connecting to that tenant's admin URL rather than by tenant ID.
- Each Microsoft module manages its own token cache, so how often you're prompted again depends on that module and your tenant's Conditional Access policies.

---

Built by [Jeff Gilles](https://github.com/jgilles-azure) · [LinkedIn](https://www.linkedin.com/in/jeff-jean-gilles-965297183) · MIT License · Contains no customer data: all tenants shown are Microsoft's fictional demo names.
