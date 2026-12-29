<#
    Static Pester tests. They parse the scripts without running them, so they work on any
    platform (including the Linux CI runner) and never touch Microsoft Graph, the registry
    or the network.
#>

[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '', Justification = 'Pester shares variables between BeforeDiscovery, BeforeAll and It blocks.')]
param ()

BeforeDiscovery {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent
    # Every script in the repository except the tests, wherever it is stored
    $scripts = Get-ChildItem -Path $repoRoot -Filter '*.ps1' -File -Recurse |
        Where-Object { $_.DirectoryName -ne $PSScriptRoot } |
        ForEach-Object {
            @{ Name = $_.FullName.Substring($repoRoot.Length + 1) -replace '\\', '/'; Path = $_.FullName }
        }
}

BeforeAll {
    $repoRoot = Split-Path -Path $PSScriptRoot -Parent

    function Get-ScriptAst {
        param ([string]$Path)
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
        return @{ Ast = $ast; Errors = $errors }
    }

    function Get-CmdletBindingArgument {
        param ($Ast, [string]$Name)
        $attribute = $Ast.ParamBlock.Attributes | Where-Object { $_.TypeName.Name -eq 'CmdletBinding' }
        $named = $attribute.NamedArguments | Where-Object { $_.ArgumentName -eq $Name }
        return $named
    }
}

Describe 'Main README: <Name>' -ForEach $scripts {
    It 'links to the script (or to the policy folder, for custom compliance)' {
        $readme = Get-Content -Path (Join-Path -Path $repoRoot -ChildPath 'README.md') -Raw
        $target = $Name -replace '/discovery\.ps1$', '/'
        $readme.Contains("]($target)") | Should -BeTrue -Because "$target must be in the Contents table"
    }
}

Describe 'All scripts: <Name>' -ForEach $scripts {
    BeforeAll {
        $parsed  = Get-ScriptAst -Path $Path
        $content = Get-Content -Path $Path -Raw
    }

    It 'parses without syntax errors' {
        $parsed.Errors.Count | Should -Be 0
    }

    It 'has comment-based help with a synopsis and an example' {
        $help = $parsed.Ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
    }

    It 'uses [CmdletBinding()]' {
        $parsed.Ast.ParamBlock.Attributes.TypeName.Name | Should -Contain 'CmdletBinding'
    }

    It 'contains no hardcoded GUIDs (tenant, client or device IDs)' {
        $content | Should -Not -Match '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    }

    It 'contains no embedded secrets' {
        $content | Should -Not -Match '(?i)(client_?secret|password)\s*=\s*["''][^"'']+["'']'
        $content | Should -Not -Match '(?i)ClientSecretCredential'
    }
}

Describe 'Cloud Reporting scripts' {
    It '<Name> requests only the read-only managed devices scope' -ForEach @(
        @{ Name = 'reporting/Get-IntuneStaleDevices.ps1' }
        @{ Name = 'reporting/Export-IntuneComplianceReport.ps1' }
    ) {
        $content = Get-Content -Path (Join-Path $repoRoot $Name) -Raw
        $content | Should -Match "DeviceManagementManagedDevices\.Read\.All"
        $content | Should -Not -Match 'ReadWrite\.All'
        $content | Should -Not -Match 'PrivilegedOperations'
    }

    It 'Get-IntuneStaleDevices.ps1 uses a server-side lastSyncDateTime filter with a supported operator' {
        $content = Get-Content -Path (Join-Path $repoRoot 'reporting/Get-IntuneStaleDevices.ps1') -Raw
        $content | Should -Match 'lastSyncDateTime lt '
    }
}

Describe 'Endpoint Troubleshooting & Autopilot scripts' {
    It '<Name> requires administrator rights' -ForEach @(
        @{ Name = 'troubleshooting/Reset-IntuneEnrollmentGuid.ps1' }
        @{ Name = 'troubleshooting/Invoke-TssIntuneDiagnostics.ps1' }
        @{ Name = 'troubleshooting/Get-AutopilotHardwareHash.ps1' }
    ) {
        $parsed = Get-ScriptAst -Path (Join-Path $repoRoot $Name)
        $parsed.Ast.ScriptRequirements.IsElevationRequired | Should -BeTrue
    }

    It 'Reset-IntuneEnrollmentGuid.ps1 supports -WhatIf with high confirm impact' {
        $parsed = Get-ScriptAst -Path (Join-Path $repoRoot 'troubleshooting/Reset-IntuneEnrollmentGuid.ps1')
        Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'SupportsShouldProcess' | Should -Not -BeNullOrEmpty
        (Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'ConfirmImpact').Argument.Value | Should -Be 'High'
    }

    It 'Reset-IntuneEnrollmentGuid.ps1 backs up keys before removing them' {
        $content = Get-Content -Path (Join-Path $repoRoot 'troubleshooting/Reset-IntuneEnrollmentGuid.ps1') -Raw
        $content.IndexOf('Export-RegistryKey -PsPath') | Should -BeLessThan $content.IndexOf('Remove-Item -Path $keyPath')
        $content | Should -Match 'ShouldProcess'
    }

    It 'Get-AutopilotHardwareHash.ps1 writes the exact Intune CSV header' {
        $content = Get-Content -Path (Join-Path $repoRoot 'troubleshooting/Get-AutopilotHardwareHash.ps1') -Raw
        $content | Should -Match ([regex]::Escape("'Device Serial Number,Windows Product ID,Hardware Hash'"))
        $content | Should -Match ([regex]::Escape("',Group Tag'"))
    }

    It 'Invoke-TssIntuneDiagnostics.ps1 points to the official TSS download' {
        $content = Get-Content -Path (Join-Path $repoRoot 'troubleshooting/Invoke-TssIntuneDiagnostics.ps1') -Raw
        $content | Should -Match ([regex]::Escape('https://aka.ms/getTSS'))
        $content | Should -Match '-AcceptEula'
    }

    It 'Invoke-TssIntuneDiagnostics.ps1 passes TSS parameters by name (hashtable splatting)' {
        $content = Get-Content -Path (Join-Path $repoRoot 'troubleshooting/Invoke-TssIntuneDiagnostics.ps1') -Raw
        # Array splatting would pass '-CollectLog' etc. to TSS.ps1 as positional strings
        $content | Should -Not -Match "@\('-[A-Za-z]"
        $content | Should -Match "AcceptEula'\]\s*=\s*\`$true"
        $content | Should -Match 'function ConvertTo-TssParameter'
    }

    It 'Test-IntuneNetworkEndpoints.ps1 is read-only' {
        $content = Get-Content -Path (Join-Path $repoRoot 'troubleshooting/Test-IntuneNetworkEndpoints.ps1') -Raw
        $content | Should -Not -Match '(?i)Set-ItemProperty|New-NetFirewallRule|Set-NetFirewall|Remove-Item|netsh(\.exe)?\s+\S+\s+(set|add|delete|reset)'
    }
}

Describe 'Packaging & SYSTEM context helpers' {
    It '<Name> supports -WhatIf and -Confirm' -ForEach @(
        @{ Name = 'win32-apps/New-IntuneWin32Package.ps1' }
        @{ Name = 'win32-apps/Invoke-SystemContextTest.ps1' }
    ) {
        $parsed = Get-ScriptAst -Path (Join-Path $repoRoot $Name)
        Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'SupportsShouldProcess' | Should -Not -BeNullOrEmpty
        (Get-Content -Path (Join-Path $repoRoot $Name) -Raw) | Should -Match 'ShouldProcess\('
    }

    It 'New-IntuneWin32Package.ps1 points to the official Content Prep Tool and verifies the output' {
        $content = Get-Content -Path (Join-Path $repoRoot 'win32-apps/New-IntuneWin32Package.ps1') -Raw
        $content | Should -Match ([regex]::Escape('https://github.com/microsoft/Microsoft-Win32-Content-Prep-Tool'))
        $content | Should -Match '\.intunewin'
        $content | Should -Match 'Test-Path -Path \$expectedFile -PathType Leaf'
    }

    It 'Invoke-SystemContextTest.ps1 requires administrator rights, links to Sysinternals and warns to check whoami' {
        $parsed  = Get-ScriptAst -Path (Join-Path $repoRoot 'win32-apps/Invoke-SystemContextTest.ps1')
        $content = Get-Content -Path (Join-Path $repoRoot 'win32-apps/Invoke-SystemContextTest.ps1') -Raw
        $parsed.Ast.ScriptRequirements.IsElevationRequired | Should -BeTrue
        $content | Should -Match ([regex]::Escape('https://learn.microsoft.com/sysinternals/downloads/psexec'))
        $content | Should -Match ([regex]::Escape('nt authority\system'))
        $content | Should -Match '-accepteula'
    }

    It 'does not commit third-party executables or packages' {
        $repoFiles = Get-ChildItem -Path $repoRoot -Recurse -File -Include '*.exe', '*.intunewin', '*.zip' |
            Where-Object { $_.FullName -notmatch '[\\/]\.git[\\/]' }
        $repoFiles | Should -BeNullOrEmpty
    }
}

Describe 'Remove-ConfigMgrClient.ps1' {
    BeforeAll {
        $path    = Join-Path -Path $repoRoot -ChildPath 'migration/Remove-ConfigMgrClient.ps1'
        $parsed  = Get-ScriptAst -Path $path
        $content = Get-Content -Path $path -Raw
    }

    It 'requires administrator rights' {
        $parsed.Ast.ScriptRequirements.IsElevationRequired | Should -BeTrue
    }

    It 'supports -WhatIf with high confirm impact' {
        Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'SupportsShouldProcess' | Should -Not -BeNullOrEmpty
        (Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'ConfirmImpact').Argument.Value | Should -Be 'High'
    }

    It 'only uninstalls behind the -Uninstall switch and ShouldProcess' {
        $parsed.Ast.ParamBlock.Parameters.Name.VariablePath.UserPath | Should -Contain 'Uninstall'
        $content.IndexOf('if (-not $Uninstall)') | Should -BeGreaterThan 0
        $content.IndexOf('if (-not $Uninstall)') | Should -BeLessThan $content.IndexOf("-ArgumentList '/uninstall'")
        $content.IndexOf('ShouldProcess($env:COMPUTERNAME') | Should -BeLessThan $content.IndexOf("-ArgumentList '/uninstall'")
    }

    It 'checks for an Intune MDM enrolment before uninstalling' {
        $content | Should -Match ([regex]::Escape("'MS DM Server'"))
        $content | Should -Match 'SkipEnrollmentCheck'
    }

    It 'detects CcmExec, ccmsetup.exe and root\ccm metadata and points to ccmsetup.log' {
        $content | Should -Match "'CcmExec'"
        $content | Should -Match ([regex]::Escape('ccmsetup\ccmsetup.exe'))
        $content | Should -Match ([regex]::Escape("'root\ccm'"))
        $content | Should -Match ([regex]::Escape('ccmsetup\Logs\ccmsetup.log'))
    }

    It 'contains no hardcoded site codes or server names' {
        $content | Should -Not -Match '(?i)/mp:|SMSSITECODE=|SMSMP='
    }
}

Describe 'Intune Remediations: <Name>' -ForEach @(
    @{ Name = 'Detect-ImeServiceHealth.ps1' }
    @{ Name = 'Remediate-ImeServiceHealth.ps1' }
) {
    BeforeAll {
        $path    = Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'remediations') -ChildPath $Name
        $parsed  = Get-ScriptAst -Path $path
        $content = Get-Content -Path $path -Raw
    }

    It 'parses without syntax errors and has help' {
        $parsed.Errors.Count | Should -Be 0
        $parsed.Ast.GetHelpContent().Synopsis | Should -Not -BeNullOrEmpty
    }

    It 'follows the exit 0 / exit 1 contract' {
        $content | Should -Match 'exit 0'
        $content | Should -Match 'exit 1'
    }

    It 'reports to the Intune portal via STDOUT (Write-Output, not Write-Host)' {
        $content | Should -Match 'Write-Output'
        $content | Should -Not -Match 'Write-Host'
    }
}

Describe 'Intune Remediations: detection is read-only' {
    It 'Detect-ImeServiceHealth.ps1 makes no changes' {
        $content = Get-Content -Path (Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'remediations') -ChildPath 'Detect-ImeServiceHealth.ps1') -Raw
        $content | Should -Not -Match '(?i)Set-Service|Start-Service|Restart-Service|Stop-Service'
    }
}

Describe 'Custom Compliance: <Name>' -ForEach @(
    @{ Name = 'defender-antivirus-health' }
    @{ Name = 'bitlocker-encryption-health' }
) {
    BeforeAll {
        $folder    = Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'custom-compliance') -ChildPath $Name
        $scriptAst = Get-ScriptAst -Path (Join-Path -Path $folder -ChildPath 'discovery.ps1')
        $script    = Get-Content -Path (Join-Path -Path $folder -ChildPath 'discovery.ps1') -Raw
        $rules     = (Get-Content -Path (Join-Path -Path $folder -ChildPath 'rules.json') -Raw | ConvertFrom-Json).Rules
    }

    It 'has discovery.ps1, rules.json and README.md' {
        foreach ($file in 'discovery.ps1', 'rules.json', 'README.md') {
            Join-Path -Path $folder -ChildPath $file | Should -Exist
        }
    }

    It 'discovery.ps1 parses and ends by returning compressed JSON' {
        $scriptAst.Errors.Count | Should -Be 0
        ($script.Trim() -split "`n")[-1].Trim() | Should -Match '^return \$\w+ \| ConvertTo-Json -Compress$'
        $script | Should -Not -Match 'Write-Host|Write-Output'
    }

    It 'rules.json has at least one rule with all required fields' {
        $rules.Count | Should -BeGreaterThan 0
        foreach ($rule in $rules) {
            foreach ($field in 'SettingName', 'Operator', 'DataType', 'Operand', 'MoreInfoUrl', 'RemediationStrings') {
                $rule.PSObject.Properties.Name | Should -Contain $field
            }
        }
    }

    It 'rules.json uses only supported operators and data types, with an en_US string' {
        foreach ($rule in $rules) {
            $rule.Operator | Should -BeIn @('IsEquals', 'NotEquals', 'GreaterThan', 'GreaterEquals', 'LessThan', 'LessEquals')
            $rule.DataType | Should -BeIn @('Boolean', 'Int64', 'Double', 'String', 'DateTime', 'Version')
            $rule.RemediationStrings.Language | Should -Contain 'en_US'
        }
    }

    It 'every SettingName in rules.json is discovered by discovery.ps1' {
        foreach ($rule in $rules) {
            $script | Should -Match ([regex]::Escape($rule.SettingName))
        }
    }

    It 'MoreInfoUrl is HTTPS and contains no tenant-specific value' {
        foreach ($rule in $rules) {
            $rule.MoreInfoUrl | Should -Match '^https://'
            $rule.MoreInfoUrl | Should -Not -Match '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-'
        }
    }
}

Describe 'Autopilot Branding' {
    BeforeAll {
        $folder     = Join-Path -Path $repoRoot -ChildPath 'autopilot-branding'
        $parsed     = Get-ScriptAst -Path (Join-Path -Path $folder -ChildPath 'Invoke-AutopilotBranding.ps1')
        $content    = Get-Content -Path (Join-Path -Path $folder -ChildPath 'Invoke-AutopilotBranding.ps1') -Raw
        $configText = Get-Content -Path (Join-Path -Path $folder -ChildPath 'config.example.json') -Raw
    }

    It 'parses without syntax errors' {
        $parsed.Errors.Count | Should -Be 0
    }

    It 'has comment-based help with a synopsis and an example' {
        $help = $parsed.Ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
    }

    It 'requires administrator rights' {
        $parsed.Ast.ScriptRequirements.IsElevationRequired | Should -BeTrue
    }

    It 'supports -WhatIf, in the script and in every function that changes the device' {
        Get-CmdletBindingArgument -Ast $parsed.Ast -Name 'SupportsShouldProcess' | Should -Not -BeNullOrEmpty
        $functions = $parsed.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) |
            Where-Object { $_.Name -match '^(Set|Remove|Clear)-' }
        @($functions).Count | Should -BeGreaterThan 0
        foreach ($function in $functions) {
            $function.Extent.Text | Should -Match 'SupportsShouldProcess' -Because $function.Name
            $function.Extent.Text | Should -Match '\$PSCmdlet\.ShouldProcess\(' -Because $function.Name
        }
    }

    It 'contains no hardcoded GUIDs, secrets or URLs in the script or sample configuration' {
        foreach ($text in $content, $configText) {
            $text | Should -Not -Match '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
            $text | Should -Not -Match '(?i)(client_?secret|password)["'']?\s*[=:]\s*["''][^"'']+["'']'
            $text | Should -Not -Match '(?i)https?://'
        }
    }

    It 'config.example.json is valid JSON and contains only settings the script accepts' {
        { $configText | ConvertFrom-Json } | Should -Not -Throw
        $config = $configText | ConvertFrom-Json
        $config.ConfigVersion | Should -Match '^\d+(\.\d+){1,3}$'
        foreach ($name in $config.PSObject.Properties.Name) {
            $content | Should -Match "'$name'"
            if ($name -ne 'ConfigVersion') { $config.$name.Enabled -is [bool] | Should -BeTrue -Because "$name.Enabled must be true or false" }
        }
    }

    It 'validates the configuration before changes and writes the detection version last' {
        $validate = $content.IndexOf('$plan = Read-BrandingConfig')
        $clear    = $content.LastIndexOf('Clear-BrandingTag')
        $apply    = $content.IndexOf('foreach ($name in $steps.Keys)')
        $tag      = $content.IndexOf("-Name 'Version' -Value `$plan.Version")
        $validate | Should -BeGreaterThan 0
        $clear    | Should -BeGreaterThan $validate
        $apply    | Should -BeGreaterThan $clear
        $tag      | Should -BeGreaterThan $apply
    }
}

Describe 'Win32 detection template' {
    BeforeAll {
        $path    = Join-Path -Path (Join-Path -Path $repoRoot -ChildPath 'win32-apps/detection') -ChildPath 'Detect-Win32AppTemplate.ps1'
        $parsed  = Get-ScriptAst -Path $path
        $content = Get-Content -Path $path -Raw
        $commands = $parsed.Ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
        $mainTry  = $parsed.Ast.EndBlock.Statements | Where-Object { $_ -is [System.Management.Automation.Language.TryStatementAst] }
    }

    It 'parses without syntax errors' {
        $parsed.Errors.Count | Should -Be 0
    }

    It 'has comment-based help with a synopsis and an example' {
        $help = $parsed.Ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
    }

    It 'does not require administrator rights' {
        $parsed.Ast.ScriptRequirements | Should -BeNullOrEmpty
    }

    It 'contains no hardcoded GUIDs, secrets or URLs' {
        $content | Should -Not -Match '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
        $content | Should -Not -Match '(?i)(client_?secret|password)\s*=\s*["''][^"'']+["'']'
        $content | Should -Not -Match '(?i)https?://'
    }

    It 'writes to STDOUT once, only when the app is detected' {
        $names = @($commands | ForEach-Object { $_.GetCommandName() })
        foreach ($name in 'Write-Host', 'Write-Warning', 'Write-Verbose', 'Write-Information', 'Write-Error') {
            $names | Should -Not -Contain $name
        }
        $output = @($commands | Where-Object { $_.GetCommandName() -eq 'Write-Output' })
        $output.Count | Should -Be 1
        $condition = $output[0].Parent.Parent.Parent
        $condition.GetType().Name | Should -Be 'IfStatementAst'
        $condition.Clauses[0].Item1.Extent.Text | Should -Be '$detected'
    }

    It 'ends with exit 0 for a result, and STDERR with exit 1 for an error' {
        @($mainTry).Count | Should -Be 1
        $mainTry.Body.Statements[-1].Extent.Text | Should -Be 'exit 0'
        $mainTry.CatchClauses[0].Body.Statements[-1].Extent.Text | Should -Be 'exit 1'
        $mainTry.CatchClauses[0].Extent.Text | Should -Match '\[Console\]::Error\.WriteLine'
    }

    It 'searches the 64-bit and WOW6432Node uninstall locations' {
        $content | Should -Match ':\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall'
        $content | Should -Match ':\\SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall'
    }
}

Describe 'Repository hygiene' {
    It 'keeps scripts in folders, with none in the root' {
        @(Get-ChildItem -Path $repoRoot -Filter '*.ps1' -File).Count | Should -Be 0
        @(Get-ChildItem -Path $repoRoot -Filter '*.ps1' -File -Recurse).Count | Should -BeGreaterThan 1
    }

    It 'has no broken relative links in the documentation' {
        foreach ($file in Get-ChildItem -Path $repoRoot -Filter '*.md' -File -Recurse) {
            $text = Get-Content -Path $file.FullName -Raw
            foreach ($link in [regex]::Matches($text, '\]\((?!https?:|#)([^)#]+)')) {
                Join-Path -Path $file.DirectoryName -ChildPath $link.Groups[1].Value | Should -Exist -Because $file.FullName
            }
        }
    }

    It 'includes a LICENSE file' {
        Join-Path $repoRoot 'LICENSE' | Should -Exist
    }

    It 'ignores generated CSV reports and registry backups' {
        $gitignore = Get-Content -Path (Join-Path $repoRoot '.gitignore') -Raw
        $gitignore | Should -Match ([regex]::Escape('*.csv'))
        $gitignore | Should -Match ([regex]::Escape('*.reg'))
        $gitignore | Should -Match ([regex]::Escape('*.exe'))
        $gitignore | Should -Match ([regex]::Escape('*.intunewin'))
    }
}
