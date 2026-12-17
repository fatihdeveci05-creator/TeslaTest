<#
  raw.ps1 - Tesla USB REMOVE_CMD, hayalet son sektorlere dayanikli surum
  Son sektorler okunamiyorsa yedek atlanir, yazim yine denenir.

  Kullanim (yonetici PowerShell):
    .\raw.ps1 -Disk 2 -Mode write -Command '/bin/sh -c ''...'''
    .\raw.ps1 -Disk 2 -Mode verify
    .\raw.ps1 -Disk 2 -Mode restore
#>
param(
  [Parameter(Mandatory = $true)][int]$Disk,
  [Parameter(Mandatory = $true)][ValidateSet('write', 'verify', 'restore')][string]$Mode,
  [string]$Command = '',
  [string]$OutDir = "$env:USERPROFILE\Desktop\tesla-usb"
)

$ErrorActionPreference = 'Stop'

$d = Get-Disk -Number $Disk
if ($d.BusType -ne 'USB') { throw "Disk $Disk USB degil (BusType=$($d.BusType)). Durdum." }
$lss = [int64]$d.LogicalSectorSize
if (-not $lss -or $lss -eq 0) { $lss = 512; Write-Warning 'Sektor boyu okunamadi, 512 varsayildi.' }
if ($lss -ne 512) { throw "Mantiksal sektor 512 degil: $lss. Durdum." }

$size = [int64]$d.Size
if (-not $size -or $size -eq 0) {
  $size = [int64](Get-CimInstance Win32_DiskDrive | Where-Object { $_.Index -eq $Disk } | Select-Object -ExpandProperty Size)
  if (-not $size) { throw 'Disk boyu okunamadi. Durdum.' }
}
if ($size % 512 -ne 0) { throw 'Disk boyu sektore tam bolunmuyor.' }

$N = [int64]($size / 512)
$offTail = ($N - 2) * 512
Write-Host "Disk: $Disk  $($d.FriendlyName)  N=$N  sektor=$lss"

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$bakHead = Join-Path $OutDir 'yedek-sektor0.bin'
$bakTail = Join-Path $OutDir 'yedek-N2.bin'

$vol = Get-Partition -DiskNumber $Disk | Where-Object { $_.DriveLetter } | Select-Object -First 1
if ($vol) {
  try { fsutil volume dismount "$($vol.DriveLetter):" | Out-Null; Write-Host "Birim ayrildi: $($vol.DriveLetter):" } catch { Write-Warning "Birim ayrilamadi: $($_.Exception.Message)" }
} else { Write-Host 'Bagli birim yok, ayirmaya gerek yok.' }

function Read-Off([int64]$off) {
  $fs = [IO.File]::Open("\\.\PhysicalDrive$Disk", 'Open', 'Read', 'ReadWrite')
  try {
    $null = $fs.Seek($off, 'Begin')
    $buf = New-Object byte[] 512
    $got = $fs.Read($buf, 0, 512)
    if ($got -ne 512) { throw "kisa okuma ($got bayt)" }
    return , $buf
  } finally { try { $fs.Close() } catch {} }
}

function Write-Off([int64]$off, [byte[]]$bytes) {
  $fs = [IO.File]::Open("\\.\PhysicalDrive$Disk", 'Open', 'ReadWrite', 'ReadWrite')
  try {
    $null = $fs.Seek($off, 'Begin')
    $fs.Write($bytes, 0, 512)
    $fs.Flush()
  } finally { try { $fs.Close() } catch {} }
}

function Write-Backup([string]$path) {
  if (-not (Test-Path $path)) { Write-Warning "Yedek yok, atlandi: $path"; return }
  if ((Get-Item $path).Length -ne 512) { Write-Warning "Yedek 512 bayt degil: $path"; return }
  Write-Host "Geri yaziliyor: $(Split-Path $path -Leaf)"
  Write-Off ([int64]0) ([IO.File]::ReadAllBytes($path))
}

if ($Mode -eq 'write') {
  if ($Command.Length -lt 8) { throw "-Command bos." }
  if (($sigLen = 24 + 1 + $Command.Length) -gt 512) { throw "Komut 512 bayta sigmiyor." }
  if ($Command -match '"') { Write-Warning 'Komutta cift tirnak var; udev tirsiz bekler.' }

  Write-Host "Sektor 0 yedekleniyor..."
  try { [IO.File]::WriteAllBytes($bakHead, (Read-Off 0)); Write-Host ("Sektor 0  : " + (Get-FileHash $bakHead -Algorithm SHA256).Hash) }
  catch { Write-Warning "Sektor 0 yedeklenemedi: $($_.Exception.Message)" }

  Write-Host "Sektor N-2 yedekleniyor (basarisiz olabilir)..."
  $tailBak = $false
  for ($i = 1; $i -le 3; $i++) {
    try { [IO.File]::WriteAllBytes($bakTail, (Read-Off $offTail)); $tailBak = $true; break }
    catch { Start-Sleep -Milliseconds 400 }
  }
  if ($tailBak) { Write-Host ("Sektor N-2: " + (Get-FileHash $bakTail -Algorithm SHA256).Hash) }
  else { Write-Warning "N-2 okunamadi, yedek yok. Geri donuste o sektor sifirlanacak." }

  $sig = [Text.Encoding]::ASCII.GetBytes("Intel Raid ISM Cfg Sig. ")
  $cmd = [Text.Encoding]::ASCII.GetBytes($Command)
  $sec = New-Object byte[] 512
  [Array]::Copy($sig, 0, $sec, 0, $sig.Length)
  $sec[$sig.Length] = 10
  [Array]::Copy($cmd, 0, $sec, ($sig.Length + 1), $cmd.Length)

  Write-Host "Sektor 0 sifirlaniyor..."
  Write-Off ([int64]0) (New-Object byte[] 512)

  Write-Host "Imza N-2'ye yaziliyor..."
  Write-Off $offTail $sec

  $ok = $false
  for ($i = 1; $i -le 4; $i++) {
    try {
      $txt = [Text.Encoding]::ASCII.GetString((Read-Off $offTail)).TrimEnd([char]0)
      if ($txt -match '^Intel Raid ISM Cfg Sig\. ' -and $txt -match 'E:REMOVE_CMD=') { $ok = $true; break }
    } catch { }
    Start-Sleep -Milliseconds 500
  }
  if (-not $ok) { Write-Warning 'N-2 geri okunamadi. Arac tarafi sansini yine de deneyebilirsin, ama bu bellek guvenilir degil.' }
  else { Write-Host 'Geri okuma dogrulandi: imza ve REMOVE_CMD yerinde.' }
  Write-Host ''
  Write-Host "Geri donus: .\raw.ps1 -Disk $Disk -Mode restore"
  Write-Host 'Simdi Explorer sag tik > Cikar, sonra aracta dene.'
}
elseif ($Mode -eq 'verify') {
  Write-Host '--- Sektor 0 (ilk 16 bayt, sifir olmali) ---'
  [BitConverter]::ToString((Read-Off 0), 0, 16)
  Write-Host '--- Sektor N-2 icerigi ---'
  [Text.Encoding]::ASCII.GetString((Read-Off $offTail)).TrimEnd([char]0)
}
elseif ($Mode -eq 'restore') {
  Write-Backup $bakHead
  if (Test-Path $bakTail) { Write-Backup $bakTail }
  else { Write-Host 'N-2 yedegi yok, sektor sifirlaniyor.'; Write-Off $offTail (New-Object byte[] 512) }
  Write-Host ''
  Write-Host 'Dogrulama:'
  $h = (Get-FileHash -InputStream ([IO.MemoryStream]::new((Read-Off 0))) -Algorithm SHA256).Hash
  Write-Host "Sektor 0 simdi : $h"
  if (Test-Path $bakHead) { Write-Host ("Sektor 0 yedek : " + (Get-FileHash $bakHead -Algorithm SHA256).Hash) }
  Write-Host 'Bellek geri alindi. Explorer''da bicimlendirmeden kullanabilirsin.'
}
