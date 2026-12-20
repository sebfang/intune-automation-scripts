@{
    # Fail the build on errors and warnings
    Severity     = @('Error', 'Warning')

    # Write-Host is used deliberately: these are interactive admin tools with coloured console output
    ExcludeRules = @('PSAvoidUsingWriteHost')
}
