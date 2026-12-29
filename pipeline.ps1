[CmdletBinding()]
param(
    [string]$Topic = $(if ($env:TOPIC) { $env:TOPIC } else { "Cerita drama pendek viral konflik tetangga di Indonesia" }),
    [string]$Voice = $(if ($env:TTS_VOICE) { $env:TTS_VOICE } else { "id-ID-ArdiNeural" }),
    [string]$AgyModel = $(if ($env:AGY_MODEL) { $env:AGY_MODEL } else { "gemini-helium-high" }),
    [int]$Port = 4173,
    [int]$Width = 720,
    [int]$Height = 1280
)

$ErrorActionPreference = "Stop"

function Assert-Command {
    param([string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Required command '$Name' was not found in PATH."
    }
}

function Assert-LastExitCode {
    param([string]$StepName)
    if ($LASTEXITCODE -ne 0) {
        throw "$StepName failed with exit code $LASTEXITCODE."
    }
}

Write-Host "=== [0/5] Checking dependencies ===" -ForegroundColor Cyan
foreach ($cmd in @("python", "node", "ffmpeg", "ffprobe")) {
    Assert-Command $cmd
}

New-Item -ItemType Directory -Force -Path "build", "output" | Out-Null

$hasAgy = [bool](Get-Command "agy" -ErrorAction SilentlyContinue)
if ($hasAgy) {
    Write-Host "=== [1/5] Generating story.json with agy ($AgyModel) ===" -ForegroundColor Cyan
    $agyPrompt = @"
Buat file story.json di root workspace untuk video drama pendek viral 3D Three.js rasio 9:16 bertema "$Topic".
Cerita harus menampilkan konflik tetangga di Indonesia yang relatable, seru, dan singkat dengan 2 karakter utama.
Gunakan format JSON valid dengan struktur:
{
  "title": "Judul drama pendek viral",
  "voice": "$Voice",
  "durationSeconds": 24,
  "narration": "Narasi lengkap bahasa Indonesia yang jelas, ekspresif, dan menarik.",
  "characters": [
    {
      "id": "karakter_1",
      "name": "Pak Joko",
      "shirtColor": "#2563eb",
      "pantsColor": "#1e293b",
      "skinColor": "#d99b72",
      "hairColor": "#1f2937",
      "position": [-1.25, 0, 0.35]
    },
    {
      "id": "karakter_2",
      "name": "Ibu Rina",
      "shirtColor": "#e11d48",
      "pantsColor": "#334155",
      "skinColor": "#e3ab86",
      "hairColor": "#7c2d12",
      "position": [1.25, 0, 0.35]
    }
  ],
  "scenes": [
    {
      "id": 1,
      "duration": 6,
      "speaker": "karakter_1",
      "speakerName": "Pak Joko",
      "subtitle": "Dialog singkat atau teks subtitle di layar",
      "narration": "Narasi adegan 1",
      "camera": { "from": [0, 2.4, 7.5], "to": [-0.8, 1.9, 4.6], "lookAt": [-0.4, 1.2, 0.3] },
      "lighting": { "background": "#87ceeb", "ambient": "#fff4e0", "sunIntensity": 1.4 }
    }
  ]
}
Pastikan file story.json benar-benar ditulis ke disk dan valid JSON.
"@

    & agy -p $agyPrompt --model $AgyModel --dangerously-skip-permissions
    Assert-LastExitCode "agy -p"
} else {
    Write-Warning "=== [1/5] 'agy' CLI tidak ditemukan. Menggunakan fallback story.json yang sudah ada di repo ==="
}

if (-not (Test-Path "story.json")) {
    throw "story.json tidak ditemukan (baik dari agy maupun fallback di repo)."
}
$null = Get-Content "story.json" -Raw | ConvertFrom-Json

$hasQoder = [bool](Get-Command "qoder" -ErrorAction SilentlyContinue)
if ($hasQoder -and $env:UPDATE_SCENE_WITH_QODER -eq "1") {
    Write-Host "=== [2/5] Updating Three.js scene with qoder ===" -ForegroundColor Cyan
    $qoderPrompt = @"
Baca story.json di root workspace lalu perbarui atau buat scene Three.js (index.html) berasio 9:16 yang menampilkan 2 karakter 3D sederhana, latar lingkungan perumahan Indonesia, kamera dinamis per adegan, dan subtitle dari story.json selama durationSeconds.
Pastikan:
1. Halaman dapat dijalankan via static HTTP server (gunakan ES module CDN Three.js).
2. Stage berasio 9:16 memenuhi viewport tanpa scrollbar.
3. Set window.__SCENE_READY__ = true setelah scene selesai inisialisasi.
"@

    & qoder -p $qoderPrompt
    Assert-LastExitCode "qoder -p"
} else {
    Write-Warning "=== [2/5] 'qoder' CLI tidak ditemukan. Menggunakan fallback index.html yang sudah ada di repo ==="
}

if (-not (Test-Path "index.html")) {
    throw "index.html tidak ditemukan (baik dari qoder maupun fallback di repo)."
}

Write-Host "=== [3/5] Generating voiceover and subtitles with edge-tts ===" -ForegroundColor Cyan
& python "scripts/generate_tts.py" `
    --story "story.json" `
    --audio "build/narration.mp3" `
    --subtitles "build/subtitles.vtt" `
    --default-voice $Voice
Assert-LastExitCode "edge-tts generation"

$audioDurationRaw = & ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "build/narration.mp3"
Assert-LastExitCode "ffprobe"
$audioDurationSec = [double]::Parse($audioDurationRaw.Trim(), [System.Globalization.CultureInfo]::InvariantCulture)
$durationMs = [int][Math]::Ceiling($audioDurationSec * 1000) + 500
Write-Host ("Audio duration: {0:F2}s (recording {1}ms)" -f $audioDurationSec, $durationMs)

Write-Host "=== [4/5] Recording Three.js scene with Playwright ===" -ForegroundColor Cyan
$serverProc = Start-Process -FilePath "python" -ArgumentList @("-m", "http.server", "$Port", "--bind", "127.0.0.1") -PassThru -WindowStyle Hidden

try {
    $ready = $false
    for ($i = 0; $i -lt 30; $i++) {
        try {
            $resp = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/" -UseBasicParsing -TimeoutSec 2
            if ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 500) {
                $ready = $true
                break
            }
        } catch {
            Start-Sleep -Milliseconds 300
        }
    }
    if (-not $ready) {
        throw "Local HTTP server did not start on port $Port."
    }

    $env:SCENE_URL = "http://127.0.0.1:$Port"
    $env:OUTPUT_WEBM = "build/raw_video.webm"
    $env:VIDEO_WIDTH = "$Width"
    $env:VIDEO_HEIGHT = "$Height"
    Remove-Item Env:DURATION_MS -ErrorAction SilentlyContinue

    & node "scripts/capture_video.mjs"
    Assert-LastExitCode "Playwright capture"
}
finally {
    if ($serverProc -and -not $serverProc.HasExited) {
        Stop-Process -Id $serverProc.Id -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "=== [5/5] Rendering final MP4 with ffmpeg ===" -ForegroundColor Cyan
& ffmpeg -y `
    -i "build/raw_video.webm" `
    -i "build/narration.mp3" `
    -c:v libx264 `
    -pix_fmt yuv420p `
    -preset medium `
    -crf 20 `
    -c:a aac `
    -b:a 192k `
    -shortest `
    -movflags +faststart `
    "output/final_video.mp4"
Assert-LastExitCode "ffmpeg render"

Write-Host "Pipeline completed! Output: output/final_video.mp4" -ForegroundColor Green
