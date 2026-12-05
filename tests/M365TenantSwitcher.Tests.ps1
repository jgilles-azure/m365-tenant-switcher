#Requires -Modules Pester
# Pester 5 tests for the pure logic in M365TenantSwitcher. These run in CI with
# no tenants and no Microsoft modules installed.

BeforeAll {
    $script:ModuleDir = Join-Path -Path $PSScriptRoot -ChildPath '../src/M365TenantSwitcher'
    Import-Module (Join-Path -Path $ModuleDir -ChildPath 'M365TenantSwitcher.psd1') -Force
    $script:Example = Join-Path -Path $ModuleDir -ChildPath 'tenants.example.json'
}

AfterAll {
    Remove-Module -Name M365TenantSwitcher -Force -ErrorAction SilentlyContinue
    Remove-Item -Path Env:\MTS_CONFIG -ErrorAction SilentlyContinue
}

Describe 'Resolve-MtsTenant' {
    BeforeAll {
        $script:Tenants = @(
            [pscustomobject]@{ name = 'Contoso Ltd';  abbreviation = 'CON'; primaryDomain = 'contoso.onmicrosoft.com' }
            [pscustomobject]@{ name = 'Contoso Labs'; abbreviation = 'CLB'; primaryDomain = 'contosolabs.onmicrosoft.com' }
            [pscustomobject]@{ name = 'Fabrikam Inc'; abbreviation = 'FAB'; primaryDomain = 'fabrikam.onmicrosoft.com' }
        )
    }

    It 'matches an exact abbreviation, case-insensitive' {
        InModuleScope M365TenantSwitcher -Parameters @{ T = $Tenants } {
            param($T) (Resolve-MtsTenant -Identity 'con' -Tenants $T).name
        } | Should -Be 'Contoso Ltd'
    }

    It 'matches an exact domain' {
        InModuleScope M365TenantSwitcher -Parameters @{ T = $Tenants } {
            param($T) (Resolve-MtsTenant -Identity 'fabrikam.onmicrosoft.com' -Tenants $T).abbreviation
        } | Should -Be 'FAB'
    }

    It 'accepts a unique partial match' {
        InModuleScope M365TenantSwitcher -Parameters @{ T = $Tenants } {
            param($T) (Resolve-MtsTenant -Identity 'fabri' -Tenants $T).abbreviation
        } | Should -Be 'FAB'
    }

    It 'refuses to guess when a partial match is ambiguous' {
        { InModuleScope M365TenantSwitcher -Parameters @{ T = $Tenants } {
            param($T) Resolve-MtsTenant -Identity 'Contoso' -Tenants $T
        } } | Should -Throw -ExpectedMessage '*matches 2 tenants*'
    }

    It 'throws when nothing matches' {
        { InModuleScope M365TenantSwitcher -Parameters @{ T = $Tenants } {
            param($T) Resolve-MtsTenant -Identity 'woodgrove' -Tenants $T
        } } | Should -Throw -ExpectedMessage '*No tenant matches*'
    }
}

Describe 'Test-MtsTenantMatch' {
    It 'passes when the tenant ID matches' {
        InModuleScope M365TenantSwitcher {
            $t = [pscustomobject]@{ primaryDomain = 'contoso.onmicrosoft.com'; tenantId = '11111111-2222-3333-4444-555555555555' }
            Test-MtsTenantMatch -Expected $t -ActualTenantId '11111111-2222-3333-4444-555555555555'
        } | Should -BeTrue
    }

    It 'fails when the tenant ID differs, even if the domain matches' {
        InModuleScope M365TenantSwitcher {
            $t = [pscustomobject]@{ primaryDomain = 'contoso.onmicrosoft.com'; tenantId = '11111111-2222-3333-4444-555555555555' }
            Test-MtsTenantMatch -Expected $t -ActualTenantId '99999999-0000-0000-0000-000000000000' -ActualDomains 'contoso.onmicrosoft.com'
        } | Should -BeFalse
    }

    It 'falls back to verified domains when no tenant ID is configured' {
        InModuleScope M365TenantSwitcher {
            $t = [pscustomobject]@{ primaryDomain = 'contoso.onmicrosoft.com'; tenantId = '' }
            Test-MtsTenantMatch -Expected $t -ActualTenantId 'anything' -ActualDomains @('contoso.com', 'contoso.onmicrosoft.com')
        } | Should -BeTrue
    }

    It 'fails when the domain is not among the verified domains' {
        InModuleScope M365TenantSwitcher {
            $t = [pscustomobject]@{ primaryDomain = 'contoso.onmicrosoft.com' }
            Test-MtsTenantMatch -Expected $t -ActualDomains @('fabrikam.onmicrosoft.com')
        } | Should -BeFalse
    }
}

Describe 'Get-MtsRemainingMinutes' {
    It 'rounds partial minutes up' {
        InModuleScope M365TenantSwitcher {
            $now = Get-Date '2026-01-01T12:00:00'
            Get-MtsRemainingMinutes -Expires $now.AddMinutes(29.5) -Now $now
        } | Should -Be 30
    }

    It 'is zero or negative once expired' {
        InModuleScope M365TenantSwitcher {
            $now = Get-Date '2026-01-01T12:00:00'
            Get-MtsRemainingMinutes -Expires $now.AddMinutes(-1) -Now $now
        } | Should -BeLessOrEqual 0
    }
}

Describe 'Config' {
    It 'loads the example config through MTS_CONFIG' {
        $env:MTS_CONFIG = $Example
        (Get-MtsTenant).Count | Should -Be 3
        (Get-MtsTenant -Search 'fab').abbreviation | Should -Be 'FAB'
    }

    It 'rejects a tenant missing a required field' {
        $bad = Join-Path -Path $TestDrive -ChildPath 'bad.json'
        '{ "tenants": [ { "name": "No Domain", "abbreviation": "NOD" } ] }' | Set-Content -Path $bad
        $env:MTS_CONFIG = $bad
        { Get-MtsTenant } | Should -Throw -ExpectedMessage "*missing required field 'primaryDomain'*"
    }

    It 'example config contains only fictional demo tenants' {
        $cfg = Get-Content -Path $Example -Raw | ConvertFrom-Json
        foreach ($t in $cfg.tenants) {
            $t.primaryDomain | Should -Match '^(contoso|fabrikam|northwindtraders)\.onmicrosoft\.com$'
            $t.tenantId      | Should -BeNullOrEmpty
        }
    }
}

Describe 'Session commands with no session' {
    It 'Get-MtsSession reports no active session' {
        { Get-MtsSession } | Should -Not -Throw
    }

    It 'Connect-MtsTenant -WhatIf signs in to nothing' {
        $env:MTS_CONFIG = $Example
        Connect-MtsTenant -Tenant CON -WhatIf -WarningAction SilentlyContinue
        InModuleScope M365TenantSwitcher { $script:Session } | Should -BeNullOrEmpty
    }
}
