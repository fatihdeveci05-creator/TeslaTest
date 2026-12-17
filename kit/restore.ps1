<#
  Tesla USB REMOVE_CMD - bellegi eski haline dondurme (yonetici PowerShell)
  prep.ps1'in yedekledigi 0. sektor ve N-2 sektorunu geri yazar, hash dogrular.

  Kullanim:  .\restore.ps1 -Disk 1 -BackupDir "$env:USERPROFILE\Desktop\tesla-usb"
#>
param(
  [Parameter(Mandatory = $true)][int]$Disk,
  [Parameter(Mandatory = $true)][string]$BackupDir
)

$ErrorActionPreference = 'Stop'

$d = Get-Disk -Number $Disk
if ($d.BusType -ne 'USB') { throw "Disk $Disk USB degil. Durdum." }
$lss = [int64]$d.LogicalSectorSize
if ($lss -ne 512) { throw "Mantiksal sektor 512 degil: $lss" }
$N = [int64]($d.Size / $lss)

$head = Join-Path $BackupDir "yedek-sektor0.bin"
$tail = Join-Path $BackupDir "yedek-N2.bin"
foreach ($f in @($head, $tail)) {
  if (-not (Test-Path $f)) { throw "Yedek bulunamadi: $f" }
  if ((Get-Item $f).Length -ne 512) { throw "Yedek 512 bayt degil: $f" }
}

function Write-Sector([int] $disk, [int64] $offset, [string] $path) {
  $bytes = [IO.File]::ReadAllBytes($path)
  $fs = [IO.File]::Open("\\.\PhysicalDrive$disk", 'Open', 'ReadWrite', 'ReadWrite')
  try {
    $null = $fs.Seek($offset, 'Begin')
    $fs.Write($bytes, 0, 512)
    $fs.Flush()
  } finally { $fs.Close() }
}

function Read-Sector([int] $disk, [int64] $offset) {
  $fs = [IO.File]::Open("\\.\PhysicalDrive$disk", 'Open', 'Read', 'ReadWrite')
  try {
    $null = $fs.Seek($offset, 'Begin')
    $buf = New-Object byte[] 512
    $null = $fs.Read($buf, 0, 512)
    $buf
  } finally { $fs.Close() }
}

Write-Sector $Disk 0 $head
Write-Sector $Disk (($N - 2) * 512) $tail

$hashHead = (Get-FileHash $head -Algorithm SHA256).Hash
$hashTail = (Get-FileHash $tail -Algorithm SHA256).Hash
$gotHead = (Read-Sector $Disk 0)
$gotTail = (Read-Sector $Disk (($N - 2) * 512))

function Hash-Bytes([byte[]] $b) {
  $sha = [Security.Cryptography.SHA256]::Create()
  try { ($sha.ComputeHash($b) | ForEach-Object { $_.ToString('x2') }) -join '' } finally { $sha.Dispose() }
}

Write-Host "Sektor 0   beklenen: $hashHead"
Write-Host "Sektor 0   okunan  : $(Hash-Bytes $gotHead)"
Write-Host "Sektor N-2 beklenen: $hashTail"
Write-Host "Sektor N-2 okunan  : $(Hash-Bytes $gotTail)"

if ((Hash-Bytes $gotHead) -ne $hashHead) { throw "Sektor 0 geri yazilamadi." }
if ((Hash-Bytes $gotTail) -ne $hashTail) { throw "Sektor N-2 geri yazilamadi." }
Write-Host ""
Write-Host "TAMAM. Bellek eski halinde. Guvenli kaldirip takabilirsin."
