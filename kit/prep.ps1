<#
  Tesla USB REMOVE_CMD - bellek hazirlama (Windows, yonetici PowerShell)
  Diski MBR'siz hale getirir, imzali sektoru sondan ikinci sektore yazar.
  Onceki hal: 0. sektor + N-2 sektoru yedeklenir (restore.ps1 ile geri donulur).

  Kullanim:
    .\prep.ps1 -Disk 1 -Command '/bin/sh -c ''...'''

  DIKKAT: -Disk numarasi USB bellegin numarasi olmali. Betik BusType=USB kontrolu yapar.
#>
param(
  [Parameter(Mandatory = $true)][int]$Disk,
  [Parameter(Mandatory = $true)][string]$Command,
  [string]$OutDir = "$env:USERPROFILE\Desktop\tesla-usb"
)

$ErrorActionPreference = 'Stop'

$d = Get-Disk -Number $Disk
if ($d.BusType -ne 'USB') { throw "Disk $Disk USB degil (BusType=$($d.BusType)). Durdum." }
$lss = [int64]$d.LogicalSectorSize
if ($lss -ne 512) { throw "Mantiksal sektor 512 degil: $lss" }
if ($d.Size % $lss -ne 0) { throw "Disk boyu sektor boyuna tam bolunmuyor." }

$N = [int64]($d.Size / $lss)
$offTail = ($N - 2) * $lss
$sectorSize = 512

# --- 1) Yedek ---
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$bakHead = Join-Path $OutDir "yedek-sektor0.bin"
$bakTail = Join-Path $OutDir "yedek-N2.bin"

function Read-Sector([int] $disk, [int64] $offset, [string] $path) {
  $fs = [IO.File]::Open("\\.\PhysicalDrive$disk", 'Open', 'Read', 'ReadWrite')
  try {
    $null = $fs.Seek($offset, 'Begin')
    $buf = New-Object byte[] $sectorSize
    $got = $fs.Read($buf, 0, $sectorSize)
    if ($got -ne $sectorSize) { throw "Kisa okuma: $got bayt" }
    [IO.File]::WriteAllBytes($path, $buf)
  } finally { $fs.Close() }
}

function Write-Sector([int] $disk, [int64] $offset, [byte[]] $bytes) {
  $fs = [IO.File]::Open("\\.\PhysicalDrive$disk", 'Open', 'ReadWrite', 'ReadWrite')
  try {
    $null = $fs.Seek($offset, 'Begin')
    $fs.Write($bytes, 0, $sectorSize)
    $fs.Flush()
  } finally { $fs.Close() }
}

Read-Sector $Disk 0 $bakHead
Read-Sector $Disk $offTail $bakTail

$hashHead = (Get-FileHash $bakHead -Algorithm SHA256).Hash
$hashTail = (Get-FileHash $bakTail -Algorithm SHA256).Hash
Write-Host ""
Write-Host "Disk      : $Disk  $($d.FriendlyName)  $($d.Size) bayt  N=$N"
Write-Host "Sektor 0  : $hashHead"
Write-Host "Sektor N-2: $hashTail"
Write-Host "Yedekler  : $OutDir"
Write-Host ""

# --- 2) Sektoru uret: imza + satir sonu + E:REMOVE_CMD=komut, kalan sifir ---
$sig = [Text.Encoding]::ASCII.GetBytes("Intel Raid ISM Cfg Sig. ")
$cmd = [Text.Encoding]::ASCII.GetBytes($Command)
if (($sig.Length + 1 + $cmd.Length) -gt $sectorSize) { throw "Komut 512 bayta sigmiyor." }
if ($Command -match '"') { Write-Warning 'Komut cift tirnak iceriyor. udev tirnaklari siler; tirsiz yaz.' }
if ($Command -notmatch '^/bin/sh -c ''') { Write-Warning 'Komut /bin/sh -c ile baslamiyor.' }

$sec = New-Object byte[] $sectorSize
[Array]::Copy($sig, 0, $sec, 0, $sig.Length)
$sec[$sig.Length] = 10
[Array]::Copy($cmd, 0, $sec, ($sig.Length + 1), $cmd.Length)

# --- 3) Yaz: 0. sektor sifirlanir (blkid tabloda durmasin), N-2'ye sektor ---
Write-Sector $Disk 0 (New-Object byte[] $sectorSize)
Write-Sector $Disk $offTail $sec

# --- 4) Geri oku ---
Read-Sector $Disk 0 (Join-Path $OutDir "dogrula-sektor0.bin")
Read-Sector $Disk $offTail (Join-Path $OutDir "dogrula-N2.bin")

$chk = [IO.File]::ReadAllBytes((Join-Path $OutDir "dogrula-N2.bin"))
$text = [Text.Encoding]::ASCII.GetString($chk).TrimEnd([char]0)

Write-Host "--- N-2 sektorunden geri okunan icerik ---"
Write-Host $text
Write-Host "--------------------------------------------"
Write-Host ""

if ($text -notmatch '^Intel Raid ISM Cfg Sig\. ') { throw "Imza geri okunamadi. Yazim basarisiz." }
if ($text -notmatch 'E:REMOVE_CMD=') { throw "REMOVE_CMD geri okunamadi." }

Write-Host "TAMAM. Guvenli kaldir:  (Get-Disk -Number $Disk) sabit disk;"
Write-Host "Asagidaki komutla baglantiyi kes:  'mountvol X: /p'  ya da Explorer'dan 'Guvenli Kaldir'."
Write-Host "Once 0. sektorun sifir oldugunu dogrula: ilk 16 bayt 00 ise tamam."
Write-Host ""
Write-Host "Geri donus icin:  .\restore.ps1 -Disk $Disk -BackupDir '$OutDir'"
