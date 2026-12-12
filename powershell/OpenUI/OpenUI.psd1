@{
    RootModule            = 'OpenUI.psm1'
    ModuleVersion         = '0.1.0'
    GUID                  = '6f0e5c52-3a1d-4c8e-9b7a-2d4f1e8a5b03'
    Author                = 'openui-connector'
    Description           = 'Native OpenUI Lang runtime for PowerShell (C# core compiled at import). Phase 1: parser, evaluator, runtime, prompt builder and SSE parser.'
    PowerShellVersion     = '5.1'
    CompatiblePSEditions  = @('Desktop', 'Core')
    FunctionsToExport     = @('Get-OpenUICoreInfo')
    CmdletsToExport       = @()
    VariablesToExport     = @()
    AliasesToExport       = @()
    PrivateData           = @{ PSData = @{ Tags = @('OpenUI', 'UI', 'LLM'); LicenseUri = '' } }
}
