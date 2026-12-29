# Forca de ataque e defesa de cada time usando varias temporadas (so placares), para Vitoria e Gols.
# Cada jogo ajusta os dois times; ajustes escolhidos nas temporadas 2023 a 2026.
$PASSO = 0.015      # quanto um jogo mexe na forca
$MEMORIA = 0.9      # quanto sobra da forca na virada de temporada
$SALTO = 0.35       # desconto de quem sobe de divisao (e bonus de quem cai)
$PASSO_LIGA = 0.004
# as segundas divisoes entram para conhecer quem acabou de subir
$LIGAS_FORCA = "eng.1", "eng.2", "ita.1", "ita.2", "ger.1", "ger.2", "esp.1", "esp.2", "bra.1", "bra.2", "por.1", "ned.1", "ned.2", "uefa.champions", "uefa.europa", "uefa.europa.conf"

# poe em cada jogo marcado os gols esperados pela forca; se faltar algum download, nao poe em nenhum
function Add-Forca($jogos, $ids) {
  # a ESPN so aceita um mes por pedido: busca varios ao mesmo tempo
  $pedidos = @(); $d = [datetime]::new(2022, 1, 1)
  while ($d -le [DateTime]::UtcNow) { foreach ($liga in $LIGAS_FORCA) { $pedidos += , @($liga, $d.ToString("yyyyMM")) }; $d = $d.AddMonths(1) }
  $respostas = $pedidos | ForEach-Object -ThrottleLimit 8 -Parallel {
    $liga, $mes = $_
    $url = "$($using:base)/$liga/scoreboard?dates=$mes&limit=500"
    $sb = $null
    for ($i = 1; $i -le 4 -and -not $sb; $i++) {
      try { $sb = [Text.Encoding]::UTF8.GetString((Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30).RawContentStream.ToArray()) | ConvertFrom-Json }
      catch { Start-Sleep -Milliseconds (800 * $i) }
    }
    if (-not $sb) { [pscustomobject]@{ falhou = "$liga $mes" }; return }
    foreach ($ev in $sb.events) {
      if (-not $ev.status.type.completed) { continue }
      $c = $ev.competitions[0].competitors
      $h = $c | Where-Object { $_.homeAway -eq "home" } | Select-Object -First 1
      $a = $c | Where-Object { $_.homeAway -eq "away" } | Select-Object -First 1
      $gh = 0; $ga = 0
      if (-not [int]::TryParse([string]$h.score, [ref]$gh) -or -not [int]::TryParse([string]$a.score, [ref]$ga)) { continue }
      [pscustomobject]@{ id = [string]$ev.id; liga = $liga; data = $ev.date; h = [string]$h.team.id; a = [string]$a.team.id; gh = $gh; ga = $ga }
    }
  }
  $falhou = @($respostas | Where-Object { $_.falhou })
  if ($falhou.Count) { Write-Host "Aviso: nao li $($falhou.Count) meses antigos ($($falhou[0].falhou)...). Vitoria e gols saem sem a forca dos times."; return }
  $lidos = @{}
  foreach ($r in $respostas) {
    $lidos[$r.id] = [pscustomobject]@{ liga = $r.liga; t = (ToUtc $r.data).ToUnixTimeSeconds() / 86400; h = $r.h; a = $r.a; gh = $r.gh; ga = $r.ga }
  }
  $att = @{}; $dfn = @{}; $ult = @{}; $ligaDe = @{}; $mu = @{}; $hv = @{}
  # estado do time na data do jogo: virada de temporada e troca de divisao
  function Update-Time($x, $liga, $t) {
    if (-not $att.ContainsKey($x)) { $att[$x] = 0.0; $dfn[$x] = 0.0 }
    if ($ult.ContainsKey($x) -and ($t - $ult[$x]) -gt 45) { $att[$x] *= $MEMORIA; $dfn[$x] *= $MEMORIA }
    if ($liga -notlike "uefa*") {
      $v = $ligaDe[$x]
      if ($v -and $v -ne $liga -and $v.Substring(0, 3) -eq $liga.Substring(0, 3)) {
        $s = if ($liga.EndsWith(".1")) { $SALTO } else { - $SALTO }
        $att[$x] -= $s; $dfn[$x] += $s
      }
      $ligaDe[$x] = $liga
    }
  }
  foreach ($g in ($lidos.Values | Sort-Object t)) {
    $l = $g.liga
    if (-not $mu.ContainsKey($l)) { $mu[$l] = [Math]::Log(1.25); $hv[$l] = 0.2 }
    Update-Time $g.h $l $g.t; Update-Time $g.a $l $g.t
    $lh = [Math]::Exp($mu[$l] + $hv[$l] + $att[$g.h] + $dfn[$g.a]); $la = [Math]::Exp($mu[$l] + $att[$g.a] + $dfn[$g.h])
    $eh = $g.gh - $lh; $ea = $g.ga - $la
    $att[$g.h] += $PASSO * $eh; $dfn[$g.a] += $PASSO * $eh; $att[$g.a] += $PASSO * $ea; $dfn[$g.h] += $PASSO * $ea
    $mu[$l] += $PASSO_LIGA * ($eh + $ea); $hv[$l] += $PASSO_LIGA * ($eh - $ea)
    $ult[$g.h] = $g.t; $ult[$g.a] = $g.t
  }
  for ($i = 0; $i -lt $jogos.Count; $i++) {
    $j = $jogos[$i]; $h, $a = $ids[$i]; $l = $j.liga; $t = $j.ts / 86400
    if (-not $mu.ContainsKey($l)) { continue }
    Update-Time $h $l $t; Update-Time $a $l $t
    # time que joga duas vezes na lista nao e descontado de novo
    $ult[$h] = $t; $ult[$a] = $t
    $j["forca"] = @([Math]::Round([Math]::Exp($mu[$l] + $hv[$l] + $att[$h] + $dfn[$a]), 3), [Math]::Round([Math]::Exp($mu[$l] + $att[$a] + $dfn[$h]), 3))
  }
  Write-Host "Forca dos times: $($lidos.Count) jogos desde 2022."
}
