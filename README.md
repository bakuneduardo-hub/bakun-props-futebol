# Bakun Props Futebol

Mesmo molde do Bakun Props (NBA e NFL), em site separado. Premier League, Série A, Bundesliga, La Liga, Brasileirão A e B, Liga Portugal, Eredivisie, Eerste Divisie, Champions League, Liga Europa e Conference League. Dados grátis da ESPN.

- `atualizar.ps1` lê os jogos da temporada e gera o `data.js` com a próxima rodada.
- `index.html` mostra chance e odd justa de resultado (1x2, dupla chance, empate anula), gols (jogo, cada time, ambas marcam), finalizações, no alvo, escanteios, cartões e faltas. Vitória e gols usam também a força dos times desde 2022 (`forca.ps1`).
- `testar_modelo.py` testa os pesos nos jogos já disputados.
- `.github/workflows/atualizar.yml` publica no GitHub Pages a cada 3 horas.
