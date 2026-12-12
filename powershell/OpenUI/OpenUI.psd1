@{
    RootModule            = 'OpenUI.psm1'
    ModuleVersion         = '0.1.0'
    GUID                  = '6f0e5c52-3a1d-4c8e-9b7a-2d4f1e8a5b03'
    Author                = 'openui-connector'
    Description           = 'Native OpenUI Lang runtime for PowerShell (C# core compiled at import). Phase 2: native WPF renderer, window host with streaming, Show-OpenUI and friends.'
    PowerShellVersion     = '5.1'
    CompatiblePSEditions  = @('Desktop', 'Core')
    FunctionsToExport     = @('Get-OpenUICoreInfo', 'Show-OpenUI', 'ConvertTo-OpenUI', 'Set-OpenUIEndpoint', 'Get-OpenUIEndpoint', 'Register-OpenUITool', 'Unregister-OpenUITool', 'Get-OpenUITool', 'Register-OpenUIDemoTools', 'Get-OpenUISample')
    CmdletsToExport       = @()
    VariablesToExport     = @()
    AliasesToExport       = @()
    PrivateData           = @{ PSData = @{ Tags = @('OpenUI', 'UI', 'LLM'); LicenseUri = '' } }
}
