# Provider presets: base URL, model, max_tokens and extra request-body fields. Key lookup order:
# Set-OpenUIEndpoint -ApiKey -> OPENUI_API_KEY -> the preset's own variable (KeyEnv).
# max_tokens is 12000 because reasoning models spend thousands of hidden tokens before the first
# visible one; the Nebius presets also switch reasoning off (about 1.5 s to the first widget).
$script:Providers = [ordered]@{
    Nebius    = [pscustomobject]@{ Name = 'Nebius'; Label = 'Nebius (DeepSeek V4.1 Flash, fast)'; BaseUrl = 'https://api.tokenfactory.nebius.com/v1'
        Model = 'deepseek-ai/DeepSeek-V4.1-Flash-1017-fast'; MaxTokens = 12000; ExtraBody = '{"chat_template_kwargs":{"thinking":false}}'; KeyEnv = 'NEBIUS_API_KEY' }
    NebiusPro = [pscustomobject]@{ Name = 'NebiusPro'; Label = 'Nebius (DeepSeek V4 Pro)'; BaseUrl = 'https://api.tokenfactory.nebius.com/v1'
        Model = 'deepseek-ai/DeepSeek-V4-Pro-0813'; MaxTokens = 12000; ExtraBody = '{"chat_template_kwargs":{"thinking":false}}'; KeyEnv = 'NEBIUS_API_KEY' }
    OpenAI    = [pscustomobject]@{ Name = 'OpenAI'; Label = 'OpenAI'; BaseUrl = 'https://api.openai.com/v1'
        Model = 'gpt-4o-mini'; MaxTokens = 12000; ExtraBody = ''; KeyEnv = 'OPENAI_API_KEY' }
}

function Set-OpenUIEndpoint {
    <#
    .SYNOPSIS
    Sets the model endpoint used by Show-OpenUI for this PowerShell session.

    .DESCRIPTION
    Session-scoped: nothing is written to disk and the key is held only as a SecureString.
    Pick a provider preset (-Provider) or give any OpenAI-compatible server (-BaseUrl and -Model:
    OpenRouter, Ollama, LM Studio, ...). -BaseUrl / -Model after -Provider override the preset.

    Presets (they also set max_tokens 12000 and, for Nebius, reasoning off):
      Nebius     DeepSeek V4.1 Flash, fast (default when only NEBIUS_API_KEY is set)
      NebiusPro  DeepSeek V4 Pro
      OpenAI     gpt-4o-mini

    The key comes from -ApiKey, else OPENUI_API_KEY, else the preset's variable (NEBIUS_API_KEY
    or OPENAI_API_KEY). The environment variables OPENUI_BASE_URL and OPENUI_MODEL are used
    for whatever is not set here.

    .PARAMETER Provider
    Nebius, NebiusPro or OpenAI.

    .PARAMETER BaseUrl
    API root, for example https://api.openai.com/v1 or http://localhost:11434/v1.

    .PARAMETER Model
    Model name sent in the request.

    .PARAMETER ApiKey
    The key as a SecureString. Local servers usually need none.

    .EXAMPLE
    Set-OpenUIEndpoint -Provider Nebius      # key from $env:NEBIUS_API_KEY

    .EXAMPLE
    Set-OpenUIEndpoint -BaseUrl https://api.openai.com/v1 -Model gpt-4o-mini -ApiKey (Read-Host -AsSecureString 'API key')

    .EXAMPLE
    Set-OpenUIEndpoint -BaseUrl http://localhost:11434/v1 -Model llama3.1
    #>
    [CmdletBinding()]
    param(
        [ValidateSet('Nebius', 'NebiusPro', 'OpenAI')][string]$Provider,
        [string]$BaseUrl,
        [string]$Model,
        [System.Security.SecureString]$ApiKey,
        [double]$Temperature = -1
    )
    if (-not $Provider -and (-not $BaseUrl -or -not $Model)) { throw 'Give -Provider (Nebius, NebiusPro, OpenAI) or both -BaseUrl and -Model.' }
    if ($BaseUrl) {
        $uri = $null
        if (-not [Uri]::TryCreate($BaseUrl, [UriKind]::Absolute, [ref]$uri) -or ($uri.Scheme -ne 'https' -and $uri.Scheme -ne 'http')) {
            throw "BaseUrl must be an http(s) URL: $BaseUrl"
        }
    }
    $script:Endpoint.Provider = [string]$Provider
    $script:Endpoint.BaseUrl = if ($BaseUrl) { $BaseUrl.TrimEnd('/') } else { '' }
    $script:Endpoint.Model = [string]$Model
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
        Provider    = $r.Provider
        BaseUrl     = $r.BaseUrl
        Model       = $r.Model
        HasApiKey   = [bool]$r.ApiKey
        Configured  = [bool]$r.Model
        Source      = if ($script:Endpoint.Model -or $script:Endpoint.Provider) { 'Set-OpenUIEndpoint' } elseif ($env:OPENUI_MODEL) { 'environment' } elseif ($r.Provider) { 'default provider' } else { 'none' }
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
    # -Provider overrides the session setting for one call (Show-OpenUI -Provider).
    param([string]$Provider = '')
    $name = $Provider
    $own = $Provider -ne ''
    if (-not $name) { $name = $script:Endpoint.Provider }
    $explicit = [bool]($script:Endpoint.BaseUrl -or $script:Endpoint.Model -or $env:OPENUI_BASE_URL -or $env:OPENUI_MODEL)
    if (-not $name -and -not $explicit -and $env:NEBIUS_API_KEY) { $name = 'Nebius' }  # default when online
    $p = $null
    if ($name) { $p = $script:Providers[$name] }
    $base = ''; $model = ''
    if (-not $own) { $base = $script:Endpoint.BaseUrl; $model = $script:Endpoint.Model }
    if (-not $base -and $p) { $base = $p.BaseUrl }
    if (-not $base) { $base = $env:OPENUI_BASE_URL }
    if (-not $base) { $base = 'https://api.openai.com/v1' }
    if (-not $model -and $p) { $model = $p.Model }
    if (-not $model) { $model = $env:OPENUI_MODEL }
    $key = ''
    if ($script:Endpoint.ApiKey) { $key = ConvertFrom-OpenUISecure $script:Endpoint.ApiKey }
    elseif ($env:OPENUI_API_KEY) { $key = $env:OPENUI_API_KEY }
    elseif ($p -and $p.KeyEnv) { $key = [string][Environment]::GetEnvironmentVariable($p.KeyEnv) }
    $extra = ''
    $max = 0
    if ($p) { $extra = $p.ExtraBody; $max = $p.MaxTokens }
    [pscustomobject]@{ Provider = if ($p) { $p.Name } else { '' }; BaseUrl = $base; Model = [string]$model; ApiKey = $key
        Temperature = $script:Endpoint.Temperature; MaxTokens = $max; ExtraBody = $extra }
}

function New-OpenUILlmOptions {
    # LlmOptions for the resolved endpoint.
    param([Parameter(Mandatory)]$Endpoint)
    $llm = New-Object OpenUI.Wpf.LlmOptions
    $llm.BaseUrl = $Endpoint.BaseUrl; $llm.Model = $Endpoint.Model; $llm.ApiKey = $Endpoint.ApiKey
    $llm.Temperature = $Endpoint.Temperature; $llm.MaxTokens = [int]$Endpoint.MaxTokens
    if ($Endpoint.ExtraBody) { $llm.ExtraBody = [OpenUI.Core.Json]::Parse($Endpoint.ExtraBody) }
    return $llm
}
