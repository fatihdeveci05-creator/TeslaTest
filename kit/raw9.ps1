<#
  raw9.ps1 - yalniz okuma: N-2 sektorunun TAM icerigini ve uzunlugunu yazar.
  Amac: payload yazarken kesilip kesilmedigini gormek.

  Kullanim (yonetici PowerShell):
    .\raw9.ps1 -Disk 2
#>
param(
  [Parameter(Mandatory = $true)][int]$Disk
)

$ErrorActionPreference = 'Stop'

if (-not ('RawIo9' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class RawIo9 {
  const uint GR = 0x80000000, SR = 1, SW = 2, OE = 3, WT = 0;
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)]
  static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr templ);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool SetFilePointerEx(IntPtr h, long dist, out long pos, uint method);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool ReadFile(IntPtr h, byte[] buf, uint len, out uint read, IntPtr ov);
  [DllImport("kernel32", SetLastError = true)]
  static extern bool CloseHandle(IntPtr h);
  public static IntPtr Open(string p) { return CreateFileW(p, GR, SR | SW, IntPtr.Zero, OE, WT, IntPtr.Zero); }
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

$d = Get-Disk -Number $Disk
if (-not $d) { throw "Disk $Disk yok." }
if ($d.BusType -ne 'USB') { throw "Disk $Disk USB degil." }
$Ntot = [int64]($d.Size / 512)
Write-Host "Disk: $Disk  $($d.FriendlyName)  N=$Ntot"

$h = [RawIo9]::Open("\\.\PhysicalDrive$Disk")
if ($h.ToInt64() -eq 0 -or $h.ToInt64() -eq -1) { throw "Aygit acilamadi: win32 $([RawIo9]::Err())" }

try {
  $buf = New-Object byte[] 512
  $got = 0
  $r = [RawIo9]::ReadAt($h, ($Ntot - 2) * 512, $buf, [ref]$got)
  if ($r -ne 0) { throw "Okuma hatasi: win32 $([RawIo9]::Err())" }
  $txt = [Text.Encoding]::ASCII.GetString($buf).TrimEnd([char]0)
  Write-Host "--- N-2 tam icerik (uzunluk: $($txt.Length)) ---"
  Write-Host $txt
  Write-Host '--- son ---'
  if ($txt -match 'done''$') { Write-Host 'SONUC: komut sonuna kadar yerinde (done ile bitiyor).' }
  elseif ($txt -match 'E:REMOVE_CMD=') { Write-Host 'SONUC: komut KESIK, sonu eksik.' }
  else { Write-Host 'SONUC: imza yok.' }
}
finally { [RawIo9]::Close($h) }
