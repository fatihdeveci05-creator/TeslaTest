<#
  raw8.ps1 - yalniz okuma: N-2 (imza) ve N-3 (PING kanali) sektorlerini yazar.
  Hicbir sey yazmaz, birimi ayirmaz.

  Kullanim (yonetici PowerShell):
    .\raw8.ps1 -Disk 2
#>
param(
  [Parameter(Mandatory = $true)][int]$Disk
)

$ErrorActionPreference = 'Stop'

if (-not ('RawIo8' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class RawIo8 {
  const uint GR = 0x80000000, GW = 0x40000000, SR = 1, SW = 2, OE = 3, WT = 0;
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr templ);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool SetFilePointerEx(IntPtr h, long dist, out long pos, uint method);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool ReadFile(IntPtr h, byte[] buf, uint len, out uint read, IntPtr ov);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool CloseHandle(IntPtr h);

  public static IntPtr Open(string p) {
    return CreateFileW(p, GR, SR | SW, IntPtr.Zero, OE, WT, IntPtr.Zero);
  }
  public static void Close(IntPtr h) { if (h != IntPtr.Zero && h != new IntPtr(-1)) CloseHandle(h); }
  public static int ReadAt(IntPtr h, long off, byte[] buf, out int got) {
    got = 0; long np; if (!SetFilePointerEx(h, off, out np, 0)) return 1;
    uint r; if (!ReadFile(h, buf, (uint)buf.Length, out r, IntPtr.Zero)) return 2;
    got = (int)r; return 0;
  }
  public static int Err() { return Marshal.GetLastWin32Error(); }
}
'@
}

function Err-Text([int]$code) {
  switch ($code) {
    2 { 'aygit dustu (dosya bulunamadi)' }
    5 { 'erisim engellendi (birim kilidi)' }
    22 { 'sektor bulunamadi' }
    1117 { 'G/C hatasi, cihaz yanit vermedi' }
    default { "win32 hata $code" }
  }
}

$d = Get-Disk -Number $Disk
if (-not $d) { throw "Disk $Disk yok." }
if ($d.BusType -ne 'USB') { throw "Disk $Disk USB degil (BusType=$($d.BusType))." }
$Ntot = [int64]($d.Size / 512)
Write-Host "Disk: $Disk  $($d.FriendlyName)  N=$Ntot"

$h = [RawIo8]::Open("\\.\PhysicalDrive$Disk")
if ($h.ToInt64() -eq 0 -or $h.ToInt64() -eq -1) { throw "Aygit acilamadi: $(Err-Text ([RawIo8]::Err()))" }

function Show-Sec([int64]$i, [string]$ad) {
  $off = ($Ntot - $i) * 512
  $buf = New-Object byte[] 512
  $got = 0
  $r = [RawIo8]::ReadAt($h, $off, $buf, [ref]$got)
  if ($r -ne 0) { Write-Host "$ad : OKUNAMADI ($(Err-Text ([RawIo8]::Err())))"; return $null }
  if ($got -ne 512) { Write-Host "$ad : KISA OKUMA ($got bayt)"; return $null }
  $hex = [BitConverter]::ToString($buf, 0, 32)
  $asc = [Text.Encoding]::ASCII.GetString($buf, 0, 64) -replace '[^\x20-\x7E]', '.'
  Write-Host "$ad hex: $hex"
  Write-Host "$ad asc: $asc"
  , $buf
}

try {
  $b3 = Show-Sec 3 'N-3 (PING kanali)'
  if ($b3) {
    $s3 = [Text.Encoding]::ASCII.GetString($b3).Trim([char]0)
    if ($s3 -match '^PING\s*$') { Write-Host 'SONUC N-3: PING var, komut root olarak CALISTI.' }
    elseif ($b3 | Where-Object { $_ -ne 0 }) { Write-Host 'SONUC N-3: PING yok, baska veri var.' }
    else { Write-Host 'SONUC N-3: sektor sifir, komut calismamis.' }
  }
  $b2 = Show-Sec 2 'N-2 (imza)'
  if ($b2) {
    $s2 = [Text.Encoding]::ASCII.GetString($b2).Trim([char]0)
    if ($s2 -match '^Intel Raid ISM Cfg Sig\. ' -and $s2 -match 'E:REMOVE_CMD=') { Write-Host 'SONUC N-2: imza ve komut yerinde.' }
    else { Write-Host 'SONUC N-2: imza eksik ya da bozuk.' }
  }
}
finally { [RawIo8]::Close($h) }
