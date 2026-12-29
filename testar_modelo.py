"""Testa a conta do site nos jogos ja disputados (so com o que se sabia antes de cada jogo)."""
import json, math, pathlib, itertools, re
H = json.loads((pathlib.Path(__file__).parent / "historico.json").read_text(encoding="utf-8"))
jogos = sorted((g for g in H.values() if "GOL" in g["home"]), key=lambda g: g["ts"])
MK = {"GOL": [0.5, 1.5, 2.5], "FIN": [8.5, 10.5, 12.5, 14.5], "ALVO": [2.5, 3.5, 4.5, 5.5], "ESC": [2.5, 3.5, 4.5, 6.5], "CART": [0.5, 1.5, 2.5, 3.5], "FAL": [8.5, 10.5, 12.5, 14.5]}
TOT = {"GOL": [1.5, 2.5, 3.5], "FIN": [20.5, 23.5, 26.5], "ALVO": [6.5, 8.5, 10.5], "ESC": [7.5, 9.5, 11.5], "CART": [2.5, 3.5, 4.5], "FAL": [20.5, 23.5, 26.5]}

def acum(k, mu, v):
    if k < 0: return 0.0
    if mu <= 0: return 1.0
    nb = v > mu * 1.05
    if nb: r = mu * mu / (v - mu); q = r / (r + mu)
    t = q ** r if nb else math.exp(-mu)
    s = t
    for n in range(1, k + 1):
        t *= (n - 1 + r) / n * (1 - q) if nb else mu / n
        s += t
    return min(1.0, s)

def media(a): return sum(a) / len(a)
def resumo(v):
    m = media(v); return m, sum((x - m) ** 2 for x in v) / max(len(v) - 1, 1)

# passagem unica: guarda, para cada jogo, o que se sabia antes
times, liga, amostras = {}, {}, []
for g in jogos:
    L = liga.setdefault(g["liga"], {k: {"home": [], "away": []} for k in MK})
    h, a = g["home"], g["away"]
    th = times.setdefault(h["id"], {k: ([], []) for k in MK}); ta = times.setdefault(a["id"], {k: ([], []) for k in MK})
    for k in MK:
        if len(L[k]["home"]) >= 20 and len(th[k][0]) >= 5 and len(ta[k][0]) >= 5:
            lh, la = media(L[k]["home"]), media(L[k]["away"])
            todos = L[k]["home"] + L[k]["away"]
            lm, lv = resumo(todos)
            lados = []
            for eu, outro, lado, sm in ((th, ta, "home", lh), (ta, th, "away", la)):
                v = eu[k][0]
                lados.append((list(v), media(outro[k][1]) / lm, sm / lm, g[lado][k], len(outro[k][1])))
            amostras.append((k, lm, lv, lados))
    for eu, outro, lado in ((th, ta, "home"), (ta, th, "away")):
        for k in MK:
            eu[k][0].append(g[lado][k]); eu[k][1].append(g["away" if lado == "home" else "home"][k]); L[k][lado].append(g[lado][k])

def prever(v, adv, mando, lm, lv, wa, wm, k0):
    n = len(v); m10, v10 = resumo(v[-10:]); mt, vt = resumo(v)
    base = 0.3 * m10 + 0.7 * mt
    var = 0.3 * (v10 + (m10 - base) ** 2) + 0.7 * (vt + (mt - base) ** 2)
    mu = (n * base + k0 * lm) / (n + k0); var = (n * var + k0 * lv) / (n + k0)
    f = (1 + wa * (adv - 1)) * (1 + wm * (mando - 1))
    return mu * f, var * f

def avaliar(wa, wm, k0, detalhe=False):
    res = {}
    for k, lm, lv, lados in amostras:
        pr = [prever(v, adv, mando, lm, lv, wa, wm, k0) for v, adv, mando, _, _ in lados]
        grupos = [(k, MK[k], mu, var, l[3]) for (mu, var), l in zip(pr, lados)]
        grupos.append((k + "_jogo", TOT[k], pr[0][0] + pr[1][0], pr[0][1] + pr[1][1], lados[0][3] + lados[1][3]))
        for nome, linhas, mu, var, real in grupos:
            for ln in linhas:
                p = 1 - acum(int(ln), mu, var)
                res.setdefault(nome, []).append((p, 1 if real > ln else 0))
    return res

brier = lambda l: sum((p - y) ** 2 for p, y in l) / len(l)
def calib(l):
    faixas = {}
    for p, y in l:
        if p < 0.5: p, y = 1 - p, 1 - y
        faixas.setdefault(min(int(p * 10), 9), []).append((p, y))
    return "  ".join(f"{100*media([p for p,_ in v]):.0f}->{100*media([y for _,y in v]):.0f} (n={len(v)})" for f, v in sorted(faixas.items()))

print("jogos:", len(jogos), "| amostras:", len(amostras))
grade = list(itertools.product([0, 0.25, 0.5, 1], [0, 0.5, 1], [0, 3, 6, 12]))
tab = {c: {n: brier(l) for n, l in avaliar(*c).items()} for c in grade}
nomes = sorted(tab[grade[0]])
for n in nomes:
    melhor = min(grade, key=lambda c: tab[c][n])
    print(f"{n:10s} sem ajuste {tab[(0,0,0)][n]:.4f} | melhor (adv,mando,k)={melhor} {tab[melhor][n]:.4f}")
geral = min(grade, key=lambda c: sum(tab[c][n] / tab[(0, 0, 0)][n] for n in nomes))
print("melhor conjunto unico:", geral)
for m in MK:
    g = min(grade, key=lambda c: tab[c][m] / tab[(0,0,0)][m] + tab[c][m+"_jogo"] / tab[(0,0,0)][m+"_jogo"])
    print(m, "-> (adv,mando,k)", g)
    r = avaliar(*g)
    print("   time:", calib(r[m])); print("   jogo:", calib(r[m + "_jogo"]))

# jogadores: so jogos como titular. k = puxao para a media da posicao (em jogos)
def grupo(pos):
    if re.match(r"(CF|F|LF|RF|ST|S)($|-)", pos): return "A"
    return "M" if "M" in pos else "D"
CH = ("FIN", "ALVO", "CART")
por_pos = {}
for g in jogos:
    for s in ("home", "away"):
        for p in g[s]["j"]:
            if p["tit"] and p["pos"] != "G": por_pos.setdefault(grupo(p["pos"]), []).append(p)
ref = {gp: {k: resumo([x[k] for x in l]) for k in CH} for gp, l in por_pos.items()}
jog, concede, am = {}, {}, []
for g in jogos:
    for lado, outro in (("home", "away"), ("away", "home")):
        c = concede.get(g[outro]["id"])
        for p in g[lado]["j"]:
            h = jog.get(p["id"], [])
            if p["tit"] and p["pos"] != "G" and len(h) >= 5 and c and len(c) >= 5:
                am.append((list(h), {k: media([x[k] for x in c]) for k in CH}, {k: p[k] for k in CH}, grupo(p["pos"])))
    for lado, outro in (("home", "away"), ("away", "home")):
        concede.setdefault(g[outro]["id"], []).append(g[lado])
        for p in g[lado]["j"]:
            if p["tit"]: jog.setdefault(p["id"], []).append(p)
med_cede = {k: media([g[s][k] for g in jogos for s in ("home", "away")]) for k in CH}
print("amostras de jogador titular:", len(am), "| medias por posicao:", {gp: {k: round(v[0], 2) for k, v in d.items()} for gp, d in ref.items()})
for k, linhas in (("FIN", [0.5, 1.5, 2.5, 3.5]), ("ALVO", [0.5, 1.5]), ("CART", [0.5])):
    res = {}
    for w, k0 in itertools.product([0, 0.25, 0.5], [0, 2, 5, 10, 20]):
        l = []
        for h, cede, real, gp in am:
            v = [x[k] for x in h]; n = len(v); m10, v10 = resumo(v[-10:]); mt, vt = resumo(v)
            base = 0.3 * m10 + 0.7 * mt; var = 0.3 * (v10 + (m10 - base) ** 2) + 0.7 * (vt + (mt - base) ** 2)
            rm, rv = ref[gp][k]
            base = (n * base + k0 * rm) / (n + k0); var = (n * var + k0 * rv) / (n + k0)
            f = 1 + w * (cede[k] / med_cede[k] - 1)
            for ln in linhas:
                p = 1 - acum(int(ln), base * f, var * f)
                l.append((p, 1 if real[k] > ln else 0))
        res[(w, k0)] = l
    best = min(res, key=lambda c: brier(res[c]))
    l = res[best]; over = [(p, y) for p, y in l if p >= 0.3]
    print(f"jogador {k}: sem ajuste {brier(res[(0,0)]):.4f} | melhor (adv,k)={best} {brier(l):.4f} | over>=30%: previsto {100*media([p for p,_ in over]):.0f} real {100*media([y for _,y in over]):.0f} (n={len(over)})")
    print("    lados favoritos:", calib(l))
    print("    over por faixa:", "  ".join(f"{100*media([p for p,_ in v]):.0f}->{100*media([y for _,y in v]):.0f} (n={len(v)})" for a, b in ((0,.15),(.15,.3),(.3,.5),(.5,.7),(.7,1.01)) for v in [[(p,y) for p,y in l if a<=p<b]] if v))

# escanteios 1x2 e handicap: total do jogo dividido entre os dois times (mesma conta do site).
# Testado tambem um peso extra para jogos so em casa / so fora: piorou o acerto, ficou de fora.
def saldo(muh, mua, disp, conc):
    mu = muh + mua; v = mu * disp; r = mu * mu / (v - mu); q = r / (r + mu)
    a = conc * muh / mu; b = conc - a; c = math.lgamma(conc) - math.lgamma(a) - math.lgamma(b)
    d = {}; p = q ** r
    for t in range(45):
        if t: p *= (t - 1 + r) / t * (1 - q)
        for i in range(t + 1):
            x = p * math.exp(math.lgamma(t + 1) - math.lgamma(i + 1) - math.lgamma(t - i + 1) + math.lgamma(i + a) + math.lgamma(t - i + b) - math.lgamma(t + conc) + c)
            d[2 * i - t] = d.get(2 * i - t, 0) + x
    s = sum(d.values()); return {k: x / s for k, x in d.items()}

print("\nescanteios, saldo do jogo (quanto menor, melhor):")
esc = [([prever(v, adv, mando, lm, lv, 0.5, 1, 12)[0] for v, adv, mando, _, _ in l], l[0][3] - l[1][3]) for k, lm, lv, l in amostras if k == "ESC"]
for disp, conc in itertools.product([1.5, 2, 2.5], [8, 12, 18]):
    erro, hc = [], []
    for (mh, ma), real in esc:
        d = saldo(mh, ma, disp, conc)
        erro.append(-math.log(max(d.get(real, 0), 1e-12)))
        for ln in (-2.5, -1.5, -0.5, 0.5, 1.5, 2.5):
            hc.append((sum(x for k, x in d.items() if k + ln > 0), 1 if real + ln > 0 else 0))
    print(f"  disp {disp} conc {conc:2d}: saldo {media(erro):.4f} | handicap {brier(hc):.4f} | {calib(hc) if (disp, conc) == (2, 12) else ''}")

# gols: resultado (1x2), total de gols e ambas marcam (mesma conta do site).
# peso = quanto da previsao vem das finalizacoes no alvo; rho = correcao de Dixon-Coles nos placares baixos
def chave(g, t): return (g["liga"], t) if g["liga"].startswith("uefa.") else t

ant, lig, am = {}, {}, []
for g in jogos:
    if "GOL" not in g["home"]: continue
    L = lig.setdefault(g["liga"], {k: {"home": [], "away": []} for k in ("GOL", "ALVO")})
    ts = {s: ant.setdefault(chave(g, g[s]["id"]), {k: ([], []) for k in ("GOL", "ALVO")}) for s in ("home", "away")}
    if len(L["GOL"]["home"]) >= 20 and all(len(t["GOL"][0]) >= 5 for t in ts.values()):
        d = {}
        for k in ("GOL", "ALVO"):
            lm, lv = resumo(L[k]["home"] + L[k]["away"])
            d[k] = [(list(ts[s][k][0]), media(ts[o][k][1]) / lm, media(L[k][s]) / lm, lm, lv) for s, o in (("home", "away"), ("away", "home"))]
        am.append((d, g["home"]["GOL"], g["away"]["GOL"]))
    for s, o in (("home", "away"), ("away", "home")):
        for k in ("GOL", "ALVO"):
            ts[s][k][0].append(g[s][k]); ts[s][k][1].append(g[o][k]); L[k][s].append(g[s][k])

def dist(mu, v):
    c = [acum(k, mu, v) for k in range(13)]
    return [c[0]] + [c[k] - c[k - 1] for k in range(1, 13)]

def placar(ph, pa, mh, ma, rho):
    m = [[x * y for y in pa] for x in ph]
    for i, j, f in ((0, 0, 1 - mh * ma * rho), (0, 1, 1 + mh * rho), (1, 0, 1 + ma * rho), (1, 1, 1 - rho)):
        m[i][j] *= max(f, 0)
    t = sum(map(sum, m))
    return {(i, j): m[i][j] / t for i in range(13) for j in range(13)}

ALVO_CFG = (0.5, 1, 12)
def esperados(d, wa, wm, k0, peso):
    out = []
    for i in range(2):
        mu, var = prever(*d["GOL"][i], wa, wm, k0)
        v, adv, mando, lm, lv = d["ALVO"][i]
        chutes = prever(v, adv, mando, lm, lv, *ALVO_CFG)[0] * d["GOL"][i][3] / lm
        novo = (1 - peso) * mu + peso * chutes
        out.append((novo, var * novo / mu if mu > 0 else novo))
    return out

def notas(wa, wm, k0, peso, rho, detalhe=False):
    r = {"1x2": [], "o25": [], "btts": []}; pares = {"1x2": [], "o25": [], "btts": []}
    for d, gh, ga in am:
        (mh, vh), (ma, va) = esperados(d, wa, wm, k0, peso)
        m = placar(dist(mh, vh), dist(ma, va), mh, ma, rho)
        p = [sum(x for (i, j), x in m.items() if f(i - j)) for f in (lambda s: s > 0, lambda s: s == 0, lambda s: s < 0)]
        real = 0 if gh > ga else 1 if gh == ga else 2
        r["1x2"].append(-math.log(max(p[real], 1e-9)))
        o = sum(x for (i, j), x in m.items() if i + j > 2); b = sum(x for (i, j), x in m.items() if i and j)
        for nome, pr, y in (("o25", o, gh + ga > 2), ("btts", b, gh > 0 and ga > 0)):
            r[nome].append((pr - y) ** 2); pares[nome].append((pr, int(y)))
        pares["1x2"] += [(p[i], int(real == i)) for i in range(3)]
    return ({k: media(v) for k, v in r.items()}, pares) if detalhe else {k: media(v) for k, v in r.items()}

print("\ngols (quanto menor, melhor):", len(am), "jogos")
freq = [media([int(f(gh - ga)) for _, gh, ga in am]) for f in (lambda s: s > 0, lambda s: s == 0, lambda s: s < 0)]
print("  chute burro (frequencia geral) 1x2:", round(-sum(x * math.log(x) for x in freq), 4))
res = {c: notas(*c) for c in itertools.product([0.25, 0.5, 1], [0.5, 1], [6, 12, 24], [0, 0.25, 0.5, 0.75], [0])}
rel = lambda c: sum(res[c][n] / res[(0.5, 1, 12, 0, 0)][n] for n in res[c])
melhor = min(res, key=rel)
for c in sorted(res, key=rel)[:5] + [(0.5, 1, 12, 0, 0)]:
    print("  (adv,mando,k,peso,rho)", c, {n: round(v, 4) for n, v in res[c].items()})
for rho in (-0.12, -0.08, -0.04, 0.04):
    print("  rho", rho, {n: round(v, 4) for n, v in notas(*melhor[:4], rho).items()})
_, pares = notas(*melhor, detalhe=True)
for n, l in pares.items():
    faixas = {}
    for p_, y in l: faixas.setdefault(int(p_ * 5), []).append((p_, y))
    print("  calibragem", n, "  ".join(f"{100*media([a for a,_ in v]):.0f}->{100*media([b for _,b in v]):.0f} (n={len(v)})" for _, v in sorted(faixas.items())))
