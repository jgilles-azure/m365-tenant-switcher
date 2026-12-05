# Contributing to M365 Tenant Switcher

Thanks for your interest! This is a personal portfolio project, but issues and pull requests are welcome.

## Before you start

- For anything bigger than a small fix, **open an issue first** so we can agree on the approach.
- Found a security problem? Don't open an issue. See [SECURITY.md](SECURITY.md).
- **Never include real customer, employer or tenant data** (names, IPs, IDs, configs or screenshots) in issues, commits or pull requests. Use Microsoft's fictional names (Contoso, Fabrikam, Northwind) and documentation IP ranges (`192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24`).

## Local setup

```powershell
Install-PSResource Pester, PSScriptAnalyzer -Scope CurrentUser
Invoke-Pester .\tests -Output Detailed
Invoke-ScriptAnalyzer -Path .\src -Recurse -Settings .\PSScriptAnalyzerSettings.psd1

# Try it safely with the fictional tenants
Import-Module .\src\M365TenantSwitcher -Force
$env:MTS_CONFIG = "$PWD\src\M365TenantSwitcher\tenants.example.json"
Connect-MtsTenant CON -WhatIf
```

## Project rules

- **Never** add code that stores or caches credentials, tokens or secrets.
- Every new service must be verified against the expected tenant after sign-in, and disconnected on mismatch.
- New logic that can be tested without a tenant needs a Pester test.
- `tenants.example.json` must contain only Microsoft's fictional demo names (a test enforces this).
- Pester and PSScriptAnalyzer must pass (CI runs both on every push).

## Pull requests

1. Fork the repo and create a branch from `main`.
2. Make your change and keep it focused on one thing.
3. Make sure the checks above pass.
4. Use a clear commit message, for example `Add stale guest account check` or `Fix port range parsing for 80-443`.
5. Open the pull request and describe **what** changed and **why**.

## License

By contributing, you agree your contribution is licensed under this repository's [MIT License](LICENSE).
