function Set-OpenUIEndpoint {
    <#
    .SYNOPSIS
    Sets the OpenAI-compatible endpoint used by Show-OpenUI for this PowerShell session.

    .DESCRIPTION
    Session-scoped: nothing is written to disk and the key is held only as a SecureString.
    The environment variables OPENUI_BASE_URL, OPENUI_MODEL and OPENUI_API_KEY are used
    for whatever is not set here. Any server that speaks the chat completions API with
    "stream": true works (OpenAI, OpenRouter, Ollama, LM Studio, ...).

    .PARAMETER BaseUrl
    API root, for example https://api.openai.com/v1 or http://localhost:11434/v1.

    .PARAMETER Model
    Model name sent in the request.

    .PARAMETER ApiKey
    The key as a SecureString. Local servers usually need none.

    .EXAMPLE
    Set-OpenUIEndpoint -BaseUrl https://api.openai.com/v1 -Model gpt-4o-mini -ApiKey (Read-Host -AsSecureString 'API key')

    .EXAMPLE
    Set-OpenUIEndpoint -BaseUrl http://localhost:11434/v1 -Model llama3.1
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BaseUrl,
        [Parameter(Mandatory)][string]$Model,
        [System.Security.SecureString]$ApiKey,
        [double]$Temperature = -1
    )
    $uri = $null
    if (-not [Uri]::TryCreate($BaseUrl, [UriKind]::Absolute, [ref]$uri) -or ($uri.Scheme -ne 'https' -and $uri.Scheme -ne 'http')) {
        throw "BaseUrl must be an http(s) URL: $BaseUrl"
    }
    $script:Endpoint.BaseUrl = $BaseUrl.TrimEnd('/')
    $script:Endpoint.Model = $Model
    $script:Endpoint.ApiKey = $ApiKey
    $script:Endpoint.Temperature = $Temperature
}

function Get-OpenUIEndpoint {
    <#
    .SYNOPSIS
    Shows the endpoint in effect (the key itself is never shown).

    .EXAMPLE
    Get-OpenUIEndpoint
    #>
    [CmdletBinding()]
    param()
    $r = Resolve-OpenUIEndpoint
    [pscustomobject]@{
        BaseUrl     = $r.BaseUrl
        Model       = $r.Model
        HasApiKey   = [bool]$r.ApiKey
        Configured  = [bool]$r.Model
        Source      = if ($script:Endpoint.Model) { 'Set-OpenUIEndpoint' } elseif ($env:OPENUI_MODEL) { 'environment' } else { 'none' }
    }
}

function ConvertFrom-OpenUISecure {
    param([System.Security.SecureString]$Secure)
    if (-not $Secure) { return '' }
    $b = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secure)
    try { return [System.Runtime.InteropServices.Marshal]::PtrToStringBSTR($b) }
    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b) }
}

function Resolve-OpenUIEndpoint {
    $base = $script:Endpoint.BaseUrl
    if (-not $base) { $base = $env:OPENUI_BASE_URL }
    if (-not $base) { $base = 'https://api.openai.com/v1' }
    $model = $script:Endpoint.Model
    if (-not $model) { $model = $env:OPENUI_MODEL }
    $key = ''
    if ($script:Endpoint.ApiKey) { $key = ConvertFrom-OpenUISecure $script:Endpoint.ApiKey }
    elseif ($env:OPENUI_API_KEY) { $key = $env:OPENUI_API_KEY }
    [pscustomobject]@{ BaseUrl = $base; Model = [string]$model; ApiKey = $key; Temperature = $script:Endpoint.Temperature }
}
