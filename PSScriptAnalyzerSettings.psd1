@{
    Severity     = @('Error', 'Warning')

    # Interactive console tool: Write-Host is intentional for colored status
    # output and the prompt tag. Structured data still goes to the pipeline.
    ExcludeRules = @(
        'PSAvoidUsingWriteHost'
    )
}
