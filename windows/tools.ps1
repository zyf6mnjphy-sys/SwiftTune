# SHA256 values from the official winget source (Gyan.FFmpeg.Essentials 9.0.2 and yt-dlp.yt-dlp 2026.12.12).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$folder = Join-Path $env:LOCALAPPDATA 'SwiftTune\Tools'
[IO.Directory]::CreateDirectory($folder) | Out-Null
function Get-SwiftTuneBinary([string]$Url, [string]$Sha256, [string]$Name) {
    $download = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.download')
    $temp = Join-Path $folder ([guid]::NewGuid().ToString('N') + '.tmp')
    $target = Join-Path $folder $Name
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $download -TimeoutSec 300
        if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $Sha256) {
            throw "Hash mismatch: $Name"
        }
        if ($Url.EndsWith('.zip')) {
            $zip = [IO.Compression.ZipFile]::OpenRead($download)
            try {
                $entry = $zip.Entries | Where-Object { $_.FullName.EndsWith("/bin/$Name") }
                if (@($entry).Count -ne 1) { throw "Cannot find $Name in archive" }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $temp)
            } finally { $zip.Dispose() }
        } else { [IO.File]::Move($download, $temp) }
        if ([IO.File]::Exists($target)) {
            if ((Get-FileHash -LiteralPath $target).Hash -ne (Get-FileHash -LiteralPath $temp).Hash) {
                throw "Existing binary differs, leaving it untouched: $target"
            }
        } else { [IO.File]::Move($temp, $target) }
        Write-Host "Verified $target"
    } finally {
        [IO.File]::Delete($download)
        [IO.File]::Delete($temp)
    }
}
Get-SwiftTuneBinary 'https://github.com/GyanD/codexffmpeg/releases/download/9.0.2/ffmpeg-9.0.2-essentials_build.zip' '60f467265b1e312373dbcd92200c2618a74850f98d3d078e94296bb3fa2047ba' 'ffmpeg.exe'
Get-SwiftTuneBinary 'https://github.com/yt-dlp/yt-dlp/releases/download/2026.12.12/yt-dlp.exe' '4ecf269cf8d492df9a1e5c8b52658a2b531bb18cb7739045229707fa3d8c76b6' 'yt-dlp.exe'
