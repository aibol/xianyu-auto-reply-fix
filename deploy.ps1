#Requires -Version 5.1
[CmdletBinding()]
param([ValidateNotNullOrEmpty()][string]$DevStateDirectory)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$dockerOptions = @('--context', 'desktop-linux')
$registry = 'harbor.aibol.com'
$service = 'xianyu-app'
$devProject = 'xianyu-auto-dev'
$devContainer = "$devProject-app"

function Assert-NativeExitCode {
    param([string]$Operation)
    if ($LASTEXITCODE -ne 0) {
        throw "$Operation failed (exit code $LASTEXITCODE)."
    }
}

function Invoke-Docker {
    param([string]$Operation, [string[]]$DockerArguments)
    docker @dockerOptions @DockerArguments
    Assert-NativeExitCode $Operation
}

function Assert-DesktopEngine {
    $context = docker context show
    Assert-NativeExitCode 'Docker context check'
    $endpoint = Invoke-Docker 'Docker endpoint check' @('context', 'inspect', 'desktop-linux', '--format', '{{.Endpoints.docker.Host}}')
    if ($env:DOCKER_HOST -or $context -cne 'desktop-linux' -or $endpoint -cne 'npipe:////./pipe/dockerDesktopLinuxEngine') {
        throw 'Select the local Docker Desktop desktop-linux context and unset DOCKER_HOST.'
    }
    $engine = Invoke-Docker 'Docker engine check' @('info', '--format', '{{.OSType}}/{{.OperatingSystem}}/{{.Architecture}}')
    $builder = Invoke-Docker 'Docker builder check' @('buildx', 'inspect')
    $description = $builder -join [Environment]::NewLine
    if ($engine -cnotmatch '^linux/Docker Desktop/(x86_64|amd64)$' -or
        $description -cnotmatch '(?m)^Driver:\s+docker[ \t]*\r?$' -or
        $description -cnotmatch '(?m)^Endpoint:\s+desktop-linux[ \t]*\r?$') {
        throw 'Deployment requires the local Linux amd64 Docker Desktop engine and builder.'
    }
}

function Assert-EnvExcluded {
    $ignore = Join-Path $PSScriptRoot 'Dockerfile.dockerignore'
    if (-not (Test-Path -LiteralPath $ignore -PathType Leaf)) {
        $ignore = Join-Path $PSScriptRoot '.dockerignore'
    }
    $excluded = $false
    foreach ($line in Get-Content -LiteralPath $ignore -Encoding UTF8) {
        $rule = $line.Trim().Replace('\', '/').Trim('/')
        if ($rule -ceq '.env') {
            $excluded = $true
        }
        elseif ($rule.StartsWith('!')) {
            # An unfamiliar exception could add .env back to the build context.
            $exception = $rule.Substring(1).TrimStart('/').Trim()
            if ($exception -notmatch '^[a-z0-9_.-]+$' -or $exception -in @('.', '..', '.env')) {
                $excluded = $false
            }
        }
    }
    if (-not $excluded) { throw "Cannot verify that '$ignore' excludes the root .env from the build context." }
}

function Read-HarborCredentials {
    $values = @{}
    $path = Join-Path $PSScriptRoot '.env'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        foreach ($line in Get-Content -LiteralPath $path -Encoding UTF8) {
            if ($line -cmatch '^\s*(HARBOR_USERNAME|HARBOR_PASSWORD)\s*=(.*)$') {
                $values[$Matches[1]] = $Matches[2]
            }
        }
    }
    $missing = @('HARBOR_USERNAME', 'HARBOR_PASSWORD') | Where-Object { [string]::IsNullOrWhiteSpace($values[$_]) }
    if ($missing) { throw "Missing or empty .env variables: $($missing -join ', ')." }
    return $values
}

function Get-LocalImageId {
    param([string]$Image)
    $metadata = Invoke-Docker "Inspecting local image '$Image'" @('image', 'inspect', '--format', '{{.Os}}/{{.Architecture}} {{.Id}}', $Image)
    if ($metadata -cnotmatch '^linux/amd64 (sha256:[a-f0-9]{64})$') {
        throw "Expected a local linux/amd64 image ID for '$Image'."
    }
    return $Matches[1]
}

function Publish-LocalImage {
    param([string]$Image, [string]$ImageId, [hashtable]$Credentials)

    $OutputEncoding = [Text.UTF8Encoding]::new($false)
    $ErrorActionPreference = 'Continue' # Windows PowerShell may surface redirected native stderr.
    try {
        $Credentials.HARBOR_PASSWORD | docker @dockerOptions login $registry --username $Credentials.HARBOR_USERNAME --password-stdin *> $null
        Assert-NativeExitCode 'Harbor login'
        if ((Get-LocalImageId $Image) -cne $ImageId) { throw 'Local release tag changed before push.' }
        $output = Invoke-Docker 'Docker push' @('push', $Image) 2>$null
        if (($output -join ' ') -cnotmatch '\bdigest:[ \t]+(sha256:[a-f0-9]{64})\b') {
            throw 'Docker did not report a push digest.'
        }
        Write-Host "Pushed $Image with digest $($Matches[1])."
    }
    catch {
        throw "$($_.Exception.Message) The script did not remove local image '$Image' ($ImageId)."
    }

    try {
        if ((Get-LocalImageId $Image) -cne $ImageId) { throw 'Local tag no longer points to the pushed image.' }
        Invoke-Docker 'Docker image removal' @('image', 'rm', $Image) 2>$null | Out-Host
    }
    catch {
        throw "Push confirmed for '$Image', but local tag cleanup failed. $($_.Exception.Message)"
    }
}

function Assert-DevContainerOwnership {
    $list = @('ps', '--all', '--format', '{{.Names}}', '--filter')
    $named = Invoke-Docker 'Development container name check' ($list + "name=^/$devContainer$")
    $owned = Invoke-Docker 'Development Compose service check' ($list + @(
        "label=com.docker.compose.project=$devProject", '--filter', "label=com.docker.compose.service=$service"
    ))
    foreach ($candidate in (@($named) + @($owned) | Where-Object { $_ } | Select-Object -Unique)) {
        $labels = (Invoke-Docker 'Development container ownership check' @(
            'inspect', '--type', 'container', '--format', '{{json .Config.Labels}}', $candidate
        )) | ConvertFrom-Json
        if ($candidate -cne $devContainer -or $labels.'com.docker.compose.project' -cne $devProject -or
            $labels.'com.docker.compose.service' -cne $service -or $labels.'com.docker.compose.project.working_dir' -ne $PSScriptRoot) {
            throw "Conflicting container '$candidate' is not owned by this development deployment."
        }
    }
}

function Wait-DevHealth {
    $url = 'http://127.0.0.1:9000/health'
    $elapsed = [Diagnostics.Stopwatch]::StartNew()
    while ($elapsed.Elapsed.TotalSeconds -lt 90) {
        try {
            $request = [Net.HttpWebRequest]::Create($url)
            $request.Proxy = $null
            $request.AllowAutoRedirect = $false
            $request.Timeout = 2000
            $request.ReadWriteTimeout = 2000
            $response = $request.GetResponse()
            try {
                $reader = [IO.StreamReader]::new($response.GetResponseStream())
                try {
                    $status = $reader.ReadToEnd() | ConvertFrom-Json
                    if ([int]$response.StatusCode -eq 200 -and $status.status -ceq 'healthy') { return }
                }
                finally { $reader.Dispose() }
            }
            finally { $response.Dispose() }
        }
        catch [Net.WebException] {
            if ($_.Exception.Response) { $_.Exception.Response.Dispose() }
        }
        Start-Sleep -Seconds 1
    }
    throw "Development health check timed out at $url. Inspect '$devContainer' with docker logs."
}

$savedEnvironment = @{}
$lock = $null
$locked = $false
$result = 0
try {
    $branch = git -C $PSScriptRoot symbolic-ref --quiet HEAD
    Assert-NativeExitCode 'Git branch check (detached HEAD is unsupported)'
    if ($branch -cnotin @('refs/heads/dev', 'refs/heads/master')) {
        throw "Unsupported Git branch '$branch'. Supported branches: dev, master."
    }
    $publish = $branch -ceq 'refs/heads/master'
    if ($publish -and $DevStateDirectory) { throw 'DevStateDirectory applies only to the dev branch.' }
    $commit = git -C $PSScriptRoot rev-parse --short HEAD
    Assert-NativeExitCode 'Git revision check'
    if ($commit -cnotmatch '^[a-f0-9]{4,64}$') { throw 'Git returned an invalid short commit.' }

    Assert-DesktopEngine
    Assert-EnvExcluded
    $lock = [Threading.Mutex]::new($false, 'Local\AibolXianyuAutoDeploy')
    try { $locked = $lock.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'Another xianyu-auto deployment is already running.' }

    $stateRoot = $PSScriptRoot
    if ($publish) {
        $image = "$registry/xianyu/xianyu-auto:master-$commit"
        $project = 'xianyu-auto-publish'
        $container = 'xianyu-auto-reply-fix'
        $bindIp = $null
        $previous = Invoke-Docker 'Local release tag check' @('image', 'ls', '--filter', "reference=$image", '--format', '{{.ID}}')
        if ($previous) { throw "Local release tag '$image' already exists. Review it before rebuilding this commit." }
        $credentials = Read-HarborCredentials
    }
    else {
        $image = 'xianyu-auto:dev-latest'
        $project = $devProject
        $container = $devContainer
        $bindIp = '127.0.0.1'
        if ($DevStateDirectory) { $stateRoot = (Resolve-Path -LiteralPath $DevStateDirectory).ProviderPath }
        $configPath = Join-Path $stateRoot 'global_config.yml'
        if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
            throw "A global_config.yml file is required in '$stateRoot'."
        }
        Assert-DevContainerOwnership
    }

    $environment = @{
        XIANYU_IMAGE = $image
        XIANYU_CONTAINER = $container
        XIANYU_BIND_IP = $bindIp
        XIANYU_STATE_DIR = $stateRoot.Replace('\', '/')
        # 允许 compose 读取仓库根目录 .env（ADMIN_PASSWORD / JWT_SECRET_KEY 等运行时配置）；
        # 显式清空这两个变量，避免外部环境禁用了 .env 加载。
        COMPOSE_DISABLE_ENV_FILE = $null
        COMPOSE_ENV_FILES = $null
        COMPOSE_REMOVE_ORPHANS = '0'
    }
    foreach ($key in $environment.Keys) {
        $savedEnvironment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
        [Environment]::SetEnvironmentVariable($key, $environment[$key], 'Process')
    }
    $compose = @('compose', '--project-directory', $PSScriptRoot, '--project-name', $project,
                 '-f', (Join-Path $PSScriptRoot 'docker-compose.yml'))

    Write-Host "Building $image from $commit for linux/amd64 with Docker layer caching enabled."
    Invoke-Docker 'Compose build' ($compose + @('build', $service))
    $imageId = Get-LocalImageId $image
    Write-Host "Local image $image ($imageId)."

    if ($publish) {
        Publish-LocalImage $image $imageId $credentials
    }
    else {
        Assert-DevContainerOwnership
        if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
            throw "A global_config.yml file is required in '$stateRoot'."
        }
        foreach ($directory in @('data', 'logs', 'backups', 'static/uploads/images')) {
            [IO.Directory]::CreateDirectory((Join-Path $stateRoot $directory)) | Out-Null
        }
        Invoke-Docker 'Development Compose startup' ($compose + @('up', '-d', '--no-build', '--pull', 'never', '--no-deps', $service))
        $running = Invoke-Docker 'Development container image check' @(
            'inspect', '--type', 'container', '--format', '{{.State.Running}} {{.Image}}', $devContainer
        )
        if ($running -cne "true $imageId") { throw "Development container is not running the built image $imageId." }
        Wait-DevHealth
        Write-Host 'Healthy. Open http://localhost:9000'
    }
}
catch {
    Write-Error -Message $_.Exception.Message -ErrorAction Continue
    $result = 1
}
finally {
    foreach ($key in $savedEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($key, $savedEnvironment[$key], 'Process')
    }
    if ($locked) { $lock.ReleaseMutex() }
    if ($lock) { $lock.Dispose() }
}
exit $result

