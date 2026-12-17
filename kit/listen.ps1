<#
  Tesla USB REMOVE_CMD - geri okuma dinleyicisi (yonetici gerekmez)
  Arac ayni Wi-Fi agindaysa, komut ciktisini buraya gonderir.

  Kullanim:  .\listen.ps1
  Sonra bu bilgisayarin yerel IP'sini ogrenip komuta yaz:
             (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch 'Loopback' }).IPAddress
#>
param([int]$Port = 8765)

$ErrorActionPreference = 'Stop'
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Any, $Port)
$listener.Start()
Write-Host "Dinleniyor: 0.0.0.0:$Port   (durdurmak icin Ctrl+C)"
Write-Host ""

try {
  while ($true) {
    $client = $listener.AcceptTcpClient()
    try {
      $client.ReceiveTimeout = 5000
      $stream = $client.GetStream()
      $buf = New-Object byte[] 65536
      $sb = New-Object Text.StringBuilder

      # Ilk paket: istek satiri + basliklar
      $n = $stream.Read($buf, 0, $buf.Length)
      if ($n -gt 0) { [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n)) }

      $deadline = (Get-Date).AddSeconds(4)
      while ((Get-Date) -lt $deadline) {
        if (-not $stream.DataAvailable) {
          if ($sb.ToString() -match "(`r`n`r`n)") { break }
          Start-Sleep -Milliseconds 100
          continue
        }
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { break }
        [void]$sb.Append([Text.Encoding]::UTF8.GetString($buf, 0, $n))
        if ($sb.ToString() -match "`r`n`r`n.*\S") { break }
      }

      $raw = $sb.ToString()
      $body = ''
      $i = $raw.IndexOf("`r`n`r`n")
      if ($i -ge 0) { $body = $raw.Substring($i + 4) }

      Write-Host ("=" * 60)
      Write-Host ("[{0}] {1}:{2}" -f (Get-Date -Format 'HH:mm:ss'), $client.Client.RemoteEndPoint.Address, $client.Client.RemoteEndPoint.Port)
      if ($body) { Write-Host $body }
      else { Write-Host ($raw.Split("`r`n")[0] -replace '\?', "`n  ?") }

      $resp = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Length: 2`r`nConnection: close`r`n`r`nok")
      $stream.Write($resp, 0, $resp.Length)
      $stream.Flush()
    } catch {
      Write-Host "okuma hatasi: $($_.Exception.Message)"
    } finally { $client.Close() }
  }
} finally {
  $listener.Stop()
}
