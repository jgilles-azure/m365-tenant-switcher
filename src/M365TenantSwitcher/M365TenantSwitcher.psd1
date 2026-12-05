@{
    RootModule        = 'M365TenantSwitcher.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '6f1d2c3a-8b4e-4d7f-9a2e-5c0b1e7d3f48'
    Author            = 'Jeff Gilles'
    Copyright         = '(c) Jeff Gilles. MIT License.'
    Description       = 'Switch between Microsoft 365 / Azure tenants safely: MFA sign-in, tenant verification, prompt tag and session timer. No stored credentials.'
    PowerShellVersion = '7.2'
    FunctionsToExport = @(
        'Get-MtsConfigPath', 'New-MtsConfig', 'Get-MtsTenant', 'Connect-MtsTenant', 'Disconnect-MtsTenant',
        'Get-MtsSession', 'Add-MtsSessionTime', 'Show-MtsMenu', 'Write-MtsPromptTag'
    )
    AliasesToExport   = @('mts')
    CmdletsToExport   = @()
    VariablesToExport = @()
    PrivateData       = @{
        PSData = @{
            Tags       = @('Microsoft365', 'Azure', 'EntraID', 'ExchangeOnline', 'Graph', 'MSP', 'MultiTenant')
            LicenseUri = 'https://github.com/jgilles-azure/m365-tenant-switcher/blob/main/LICENSE'
            ProjectUri = 'https://github.com/jgilles-azure/m365-tenant-switcher'
        }
    }
}
