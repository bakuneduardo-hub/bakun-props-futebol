$ErrorActionPreference = "Continue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$base = "https://site.api.espn.com/apis/site/v2/sports/soccer"
$pasta = Split-Path -Parent $MyInvocation.MyCommand.Path
$LIGAS = [ordered]@{ "eng.1" = "Premier League"; "ita.1" = "Serie A"; "ger.1" = "Bundesliga"; "esp.1" = "La Liga"
  "bra.1" = ("Brasileir" + [char]0xE3 + "o A"); "bra.2" = ("Brasileir" + [char]0xE3 + "o B"); "por.1" = "Liga Portugal"; "ned.1" = "Eredivisie"; "ned.2" = "Eerste Divisie"
  "uefa.champions" = "Champions League"; "uefa.europa" = "Liga Europa"; "uefa.europa.conf" = "Conference League" }
# nos torneios europeus o time tem historico separado, so com os jogos daquele torneio
function Chave($liga, $id) { if ($liga -like "uefa.*") { "${liga}:$id" } else { [string]$id } }
# se a ESPN falhar numa destas, o site sai assim mesmo, so sem essa liga
$PRINCIPAIS = "eng.1", "ita.1", "ger.1", "esp.1"
# temporada de janeiro a dezembro; as outras vao de julho a junho
$ANUAIS = "bra.1", "bra.2"
$utf8 = New-Object Text.UTF8Encoding($false)

function Get-Json($url) {
  for ($i = 1; $i -le 3; $i++) {
    try {
      $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 30
      $txt = [Text.Encoding]::UTF8.GetString($resp.RawContentStream.ToArray())
      return ($txt | ConvertFrom-Json)
    } catch { Start-Sleep -Milliseconds 800 }
  }
  return $null
}
function ToUtc($v) {
  if ($v -is [datetime]) { return [DateTimeOffset]::new($v.ToUniversalTime(), [TimeSpan]::Zero) }
  return [DateTimeOffset]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal)
}
# devolve $null se o numero nao veio (nao inventa zero)
function Stat($lista, $nome) {
  foreach ($s in $lista) { if ($s.name -eq $nome) { $o = 0.0; if ([double]::TryParse([string]$s.displayValue, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$o)) { return [int]$o } } }
  return $null
}

# gols no tempo normal: com prorrogacao, soma so os dois primeiros tempos quando a ESPN informa
function Gols($ev, $c) {
  $parciais = @($c.linescores | Where-Object { $_ })
  if ($ev.status.type.name -ne "STATUS_FULL_TIME" -and $parciais.Count -ge 2) { return [int]$parciais[0].value + [int]$parciais[1].value }
  $o = 0
  if ([int]::TryParse([string]$c.score, [ref]$o)) { return $o }
  return $null
}

# resumo de um jogo encerrado
function Ler-Jogo($liga, $ev) {
  $m = Get-Json "$base/$liga/summary?event=$($ev.id)"
  if (-not $m -or -not $m.boxscore.teams) { return $null }
  $comp = $ev.competitions[0]
  $jogo = [ordered]@{ liga = $liga; ts = (ToUtc $ev.date).ToUnixTimeSeconds() }
  foreach ($lado in "home", "away") {
    $c = $comp.competitors | Where-Object { $_.homeAway -eq $lado } | Select-Object -First 1
    $bt = $m.boxscore.teams | Where-Object { [string]$_.team.id -eq [string]$c.team.id } | Select-Object -First 1
    $st = $bt.statistics
    $fin = Stat $st "totalShots"; $alvo = Stat $st "shotsOnTarget"; $esc = Stat $st "wonCorners"
    $ama = Stat $st "yellowCards"; $ver = Stat $st "redCards"; $fal = Stat $st "foulsCommitted"
    $gol = Gols $ev $c
    if ($null -eq $fin -or $null -eq $esc -or $null -eq $ama -or $null -eq $fal -or $null -eq $gol) { return $null }
    $jogadores = @()
    $r = $m.rosters | Where-Object { [string]$_.team.id -eq [string]$c.team.id } | Select-Object -First 1
    foreach ($p in $r.roster) {
      if ((Stat $p.stats "appearances") -lt 1) { continue }
      $jogadores += [ordered]@{ id = [string]$p.athlete.id; nome = $p.athlete.displayName; pos = [string]$p.position.abbreviation; tit = [int][bool]$p.starter
        FIN = (Stat $p.stats "totalShots"); ALVO = (Stat $p.stats "shotsOnTarget"); CART = ((Stat $p.stats "yellowCards") + (Stat $p.stats "redCards")) }
    }
    $jogo[$lado] = [ordered]@{ id = [string]$c.team.id; nome = $c.team.displayName; sigla = $c.team.abbreviation
      GOL = $gol; FIN = $fin; ALVO = $alvo; ESC = $esc; CART = ($ama + $ver); FAL = $fal; j = $jogadores }
  }
  # jogo sem estatistica preenchida
  if ($jogo.home.FIN + $jogo.away.FIN -eq 0) { return $null }
  return $jogo
}

$arqHist = Join-Path $pasta "historico.json"
$hist = @{}
if (Test-Path $arqHist) { $hist = Get-Content $arqHist -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable }

$agoraUtc = [DateTimeOffset]::UtcNow
$ano = if ($agoraUtc.Month -ge 7) { $agoraUtc.Year } else { $agoraUtc.Year - 1 }
$meses = @(); $d = [datetime]::new($ano, 7, 1)
while ($d -le $agoraUtc.UtcDateTime.AddMonths(1)) { $meses += $d.ToString("yyyyMM"); $d = $d.AddMonths(1) }

$proximos = @(); $falhas = 0; $novos = 0
$desde = @{}; $foraDoAr = @()
function Meses-Ano($a) { 1..12 | ForEach-Object { "{0}{1:00}" -f $a, $_ } }
foreach ($liga in $LIGAS.Keys) {
  $pre = @()
  $lidos = $meses
  if ($liga -in $ANUAIS) {
    $y = $agoraUtc.Year; $limite = $agoraUtc.UtcDateTime.AddMonths(2).ToString("yyyyMM")
    $lidos = @((Meses-Ano $y) + (Meses-Ano ($y + 1)) | Where-Object { $_ -le $limite })
    $desde[$liga] = [DateTimeOffset]::new($y, 1, 1, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeSeconds()
    # temporada nova ainda com pouco jogo (menos de 60): usa tambem a anterior
    $ini = $desde[$liga]
    if (@($hist.Values | Where-Object { $_.liga -eq $liga -and $_.ts -ge $ini }).Count -lt 60) {
      $feitos = 0
      foreach ($mes in ($lidos | Where-Object { $_ -le $agoraUtc.ToString("yyyyMM") })) {
        $s = Get-Json "$base/$liga/scoreboard?dates=$mes"
        $feitos += @($s.events | Where-Object { $_.status.type.completed }).Count
      }
      if ($feitos -lt 60) {
        $lidos = @(Meses-Ano ($y - 1)) + $lidos
        $desde[$liga] = [DateTimeOffset]::new($y - 1, 1, 1, 0, 0, 0, [TimeSpan]::Zero).ToUnixTimeSeconds()
      }
    }
  }
  foreach ($mes in $lidos) {
    $sb = Get-Json "$base/$liga/scoreboard?dates=$mes"
    if (-not $sb) {
      Write-Host "Aviso: nao li $liga $mes."
      if ($liga -in $PRINCIPAIS) { $falhas++ } else { $foraDoAr += $liga }
      continue
    }
    foreach ($ev in $sb.events) {
      if ($ev.status.type.state -eq "pre") { $pre += $ev; continue }
      if (-not $ev.status.type.completed) { continue }
      if ($hist.ContainsKey([string]$ev.id)) {
        # historico antigo, sem gols: completa com o placar
        $velho = $hist[[string]$ev.id]
        if ($null -eq $velho.home.GOL) {
          foreach ($c in $ev.competitions[0].competitors) { $velho[$c.homeAway].GOL = Gols $ev $c }
        }
        continue
      }
      $j = Ler-Jogo $liga $ev
      if ($j) { $hist[[string]$ev.id] = $j; $novos++; if ($novos % 50 -eq 0) { Write-Host "  $novos jogos lidos..." } }
      else { Write-Host "Sem estatistica: $liga $($ev.shortName) ($($ev.id))" }
      Start-Sleep -Milliseconds 80
    }
  }
  # proxima rodada da liga: do primeiro jogo ainda nao comecado ate 8 dias depois
  $pre = @($pre | Where-Object { (ToUtc $_.date) -gt $agoraUtc } | Sort-Object { ToUtc $_.date })
  if ($pre.Count -and $liga -notin $foraDoAr) {
    $fim = (ToUtc $pre[0].date).AddDays(8)
    foreach ($ev in $pre) { if ((ToUtc $ev.date) -le $fim) { $proximos += @{ liga = $liga; ev = $ev } } }
  }
}
[IO.File]::WriteAllText($arqHist, ($hist | ConvertTo-Json -Depth 6 -Compress), $utf8)
Write-Host "Historico: $($hist.Count) jogos ($novos novos)."

# monta o data.js so com os times que tem jogo marcado
$dias = "dom", "seg", "ter", "qua", "qui", "sex", ("s" + [char]0xE1 + "b")
$jogos = @(); $querem = @{}; $ids = @()
foreach ($p in ($proximos | Sort-Object { ToUtc $_.ev.date })) {
  $comp = $p.ev.competitions[0]
  $c = $comp.competitors | Where-Object { $_.homeAway -eq "home" } | Select-Object -First 1
  $f = $comp.competitors | Where-Object { $_.homeAway -eq "away" } | Select-Object -First 1
  $q = (ToUtc $p.ev.date).ToOffset([TimeSpan]::FromHours(-3))
  $jogos += [ordered]@{ liga = $p.liga; ts = $q.ToUnixTimeSeconds(); hora = $dias[[int]$q.DayOfWeek] + " " + $q.ToString("dd/MM HH:mm")
    casa = (Chave $p.liga $c.team.id); fora = (Chave $p.liga $f.team.id); casaNome = $c.team.displayName; foraNome = $f.team.displayName }
  $ids += , @([string]$c.team.id, [string]$f.team.id)
  $querem[(Chave $p.liga $c.team.id)] = $true; $querem[(Chave $p.liga $f.team.id)] = $true
}

$times = @{}
# brasileiras: so a temporada em uso, e so jogos da liga do proximo confronto (quem subiu ou caiu nao mistura)
$ligaDe = @{}; foreach ($j in $jogos) { $ligaDe[$j.casa] = $j.liga; $ligaDe[$j.fora] = $j.liga }
$validos = @($hist.Values | Where-Object { $null -ne $_.home.GOL -and (-not $desde.ContainsKey($_.liga) -or $_.ts -ge $desde[$_.liga]) })
foreach ($g in ($validos | Sort-Object { $_.ts })) {
  $data = [DateTimeOffset]::FromUnixTimeSeconds($g.ts).ToOffset([TimeSpan]::FromHours(-3)).ToString("d/M")
  foreach ($lado in "home", "away") {
    $eu = $g[$lado]; $outro = if ($lado -eq "home") { $g["away"] } else { $g["home"] }
    $id = Chave $g.liga $eu.id
    if (-not $querem.ContainsKey($id)) { continue }
    if (($g.liga -in $ANUAIS -or $ligaDe[$id] -in $ANUAIS) -and $g.liga -ne $ligaDe[$id]) { continue }
    if (-not $times.ContainsKey($id)) { $times[$id] = [ordered]@{ nome = $eu.nome; liga = $g.liga; jogos = [Collections.ArrayList]@(); elenco = [ordered]@{} } }
    $t = $times[$id]
    [void]$t.jogos.Add([ordered]@{ d = $data; adv = $outro.sigla; advId = $outro.id; casa = [int]($lado -eq "home")
      GOL = $eu.GOL; cGOL = $outro.GOL; FIN = $eu.FIN; ALVO = $eu.ALVO; ESC = $eu.ESC; CART = $eu.CART; FAL = $eu.FAL; cFAL = $outro.FAL; cFIN = $outro.FIN; cALVO = $outro.ALVO; cESC = $outro.ESC; cCART = $outro.CART })
    foreach ($a in $eu.j) {
      if (-not $t.elenco.Contains($a.id)) { $t.elenco[$a.id] = [ordered]@{ nome = $a.nome; pos = ""; jogos = [Collections.ArrayList]@() } }
      $x = $t.elenco[$a.id]
      if ($a.pos -and $a.pos -ne "SUB") { $x.pos = $a.pos }
      [void]$x.jogos.Add([ordered]@{ d = $data; adv = $outro.sigla; casa = [int]($lado -eq "home"); tit = $a.tit; n = $t.jogos.Count; FIN = $a.FIN; ALVO = $a.ALVO; CART = $a.CART })
    }
  }
}
# media da liga por time por jogo (mandante e visitante)
$medias = [ordered]@{}
foreach ($liga in $LIGAS.Keys) {
  $gs = @($validos | Where-Object { $_.liga -eq $liga })
  $o = [ordered]@{ nome = $LIGAS[$liga]; n = $gs.Count }
  foreach ($k in "GOL", "FIN", "ALVO", "ESC", "CART", "FAL") {
    if ($gs.Count) {
      $h = ($gs | ForEach-Object { $_.home[$k] } | Measure-Object -Average).Average
      $a = ($gs | ForEach-Object { $_.away[$k] } | Measure-Object -Average).Average
      $o[$k] = @([Math]::Round($h, 3), [Math]::Round($a, 3))
    }
  }
  $medias[$liga] = $o
}
# jogador: so quem apareceu em 3 jogos ou mais
foreach ($t in $times.Values) {
  $el = @($t.elenco.Values | Where-Object { $_.jogos.Count -ge 3 -and $_.pos -ne "G" })
  $t.elenco = $el
}
Write-Host ("PRONTO: {0} jogos marcados, {1} times, {2} falhas de leitura." -f $jogos.Count, $times.Count, $falhas)
# sem jogos ou leitura incompleta: mantem o arquivo anterior
if ($jogos.Count -eq 0 -or $falhas -gt 0) { exit 1 }
. (Join-Path $pasta "forca.ps1")
Add-Forca $jogos $ids
$agora = $agoraUtc.ToOffset([TimeSpan]::FromHours(-3)).ToString("dd/MM/yyyy HH:mm")
$saida = [ordered]@{ atualizado = $agora; ligas = $medias; jogos = $jogos; times = $times }
[IO.File]::WriteAllText((Join-Path $pasta "data.js"), "window.BAKUN = $($saida | ConvertTo-Json -Depth 7 -Compress);", $utf8)
