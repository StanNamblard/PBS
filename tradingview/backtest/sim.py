"""Simulateur de la stratégie FVG (contexte H1, exécution sur TF inférieure).
Proxy : exécution en M15 (données disponibles), contexte H1 et H4 rééchantillonnés.
"""
import numpy as np, pandas as pd, numba as nb, sys, os

DATA = "/tmp/claude-0/data/hd"
SPREAD = {"EURUSD": 12, "GBPUSD": 14, "USDJPY": 12, "AUDUSD": 14, "USDCAD": 16, "USDCHF": 16,
          "EURGBP": 18, "EURJPY": 18, "EURCHF": 20, "GBPJPY": 25, "AUDJPY": 20, "XAUUSD": 35}

def ema(x, n):
    a = 2.0 / (n + 1); out = np.empty_like(x); out[0] = x[0]
    for i in range(1, len(x)): out[i] = a * x[i] + (1 - a) * out[i - 1]
    return out

def atr(h, l, c, n=14):
    pc = np.concatenate([[c[0]], c[:-1]])
    tr = np.maximum(h - l, np.maximum(abs(h - pc), abs(l - pc)))
    out = np.empty_like(tr); out[0] = tr[0]; a = 1.0 / n
    for i in range(1, len(tr)): out[i] = a * tr[i] + (1 - a) * out[i - 1]
    return out

def load(sym):
    cache = f"/tmp/claude-0/sim/{sym}.npz"
    if os.path.exists(cache):
        return dict(np.load(cache))
    d = pd.read_csv(f"{DATA}/{sym}/{sym}m15.csv", parse_dates=["Date"]).set_index("Date")
    d = d[~d.index.duplicated()].sort_index()
    h1 = d.resample("1h").agg({"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
    h4 = h1.resample("4h").agg({"open": "first", "high": "max", "low": "min", "close": "last"}).dropna()
    # index du dernier H1 CLÔTURÉ à la clôture de chaque M15
    t = d.index
    hour = t.floor("1h")
    nxt_hour = np.append(hour[1:].values, np.datetime64("2100-01-01"))
    h1_pos = h1.index.get_indexer(hour)
    closes_h1 = (nxt_hour != hour.values)          # cette M15 clôture l'heure
    lastH1 = np.where(closes_h1, h1_pos, h1_pos - 1)
    h4b = t.floor("4h"); nxt4 = np.append(h4b[1:].values, np.datetime64("2100-01-01"))
    h4_pos = h4.index.get_indexer(h4b)
    lastH4 = np.where(nxt4 != h4b.values, h4_pos, h4_pos - 1)
    out = dict(o=d.open.values, h=d.high.values, l=d.low.values, c=d.close.values,
               hour=t.hour.values.astype(np.int64), day=(t.year.values * 10000 + t.month.values * 100 + t.day.values).astype(np.int64),
               year=t.year.values.astype(np.int64), wd=t.dayofweek.values.astype(np.int64),
               lastH1=lastH1.astype(np.int64), newH1=closes_h1,
               hO=h1.open.values, hH=h1.high.values, hL=h1.low.values, hC=h1.close.values,
               lastH4=lastH4.astype(np.int64), h4C=h4.close.values)
    out["atrE"] = atr(out["h"], out["l"], out["c"])
    out["hATR"] = atr(out["hH"], out["hL"], out["hC"])
    out["e50"] = ema(out["hC"], 50); out["e200"] = ema(out["hC"], 200)
    out["h4e50"] = ema(out["h4C"], 50); out["h4e200"] = ema(out["h4C"], 200)
    np.savez(cache, **out)
    return out

# ---- paramètres (index dans le vecteur p) ----
P = dict(retr=0, lbH1=1, cwin=2, slope=3, useLTF=4, gap=5, strong=6, minStop=7, maxStop=8, room=9,
         slm=10, beR=11, partR=12, partPct=13, tpR=14, swing=15, sessA=16, sessB=17, maxTr=18, maxLoss=19,
         protect=20, confLen=21, h4=22, disp=23, firstTouch=24, reclaim=25, minFvg=26, beOn=27,
         ltfH1Only=28, emaTrail=29, nyClose=30, brk=31, brkLen=32, brkWin=33)
BASE = dict(retr=50, lbH1=48, cwin=8, slope=0, useLTF=1, gap=0.1, strong=1, minStop=1.0, maxStop=1.5, room=2.0,
            slm=0.1, beR=1.0, partR=2.0, partPct=50, tpR=6.0, swing=2, sessA=9, sessB=21, maxTr=3, maxLoss=2,
            protect=50, confLen=3, h4=0, disp=0, firstTouch=0, reclaim=0, minFvg=0.25, beOn=1,
            ltfH1Only=0, emaTrail=0, nyClose=0, brk=0, brkLen=50, brkWin=10)

def vec(params):
    p = np.zeros(len(P))
    for k, v in params.items(): p[P[k]] = v
    return p

MAXF = 256

@nb.njit(cache=True)
def run(o, h, l, c, hour, day, wd, lastH1, newH1, hO, hH, hL, hC, hATR, e50, e200, lastH4, h4C, h4e50, h4e200,
        atrE, spread, p, brkU, brkD):
    n = len(c)
    retr = p[0] / 100.0; lbH1 = int(p[1]); cwin = int(p[2]); slope = p[3] > 0; useLTF = p[4] > 0
    gap = p[5]; strong = p[6] > 0; minStop = p[7]; maxStop = p[8]; room = p[9]; slm = p[10]
    beR = p[11]; partR = p[12]; partPct = p[13] / 100.0; tpR = p[14]; sw = int(p[15])
    sA = int(p[16]); sB = int(p[17]); maxTr = int(p[18]); maxLoss = int(p[19]); protect = p[20] / 100.0
    confLen = int(p[21]); useH4 = p[22] > 0; disp = p[23]; firstTouch = p[24] > 0; reclaim = p[25] > 0
    minFvg = p[26]; beOn = p[27] > 0; emaTrail = p[29] > 0; nyClose = p[30] > 0
    lbE = lbH1 * 4
    # FVG storage
    fst = np.full(MAXF, -1); fdir = np.zeros(MAXF, np.int64); ftf = np.zeros(MAXF, np.int64)
    ftop = np.zeros(MAXF); fbot = np.zeros(MAXF); flvl = np.zeros(MAXF); fid = np.zeros(MAXF, np.int64)
    fcb = np.zeros(MAXF, np.int64); farm = np.zeros(MAXF, np.bool_); farmb = np.zeros(MAXF, np.int64)
    fext = np.zeros(MAXF); ftouched = np.zeros(MAXF, np.bool_)
    # résultats
    res_R = np.zeros(n // 4 + 10); res_bar = np.zeros(n // 4 + 10, np.int64); res_dir = np.zeros(n // 4 + 10, np.int64)
    res_tf = np.zeros(n // 4 + 10, np.int64); nres = 0
    inT = False; tdir = 0; ent = 0.0; risk = 0.0; csl = 0.0; be = False; part = False; ebar = 0; rem = 1.0
    acc = 0.0; ttf = 0
    curDay = -1; dR = 0.0; dPk = 0.0; dTr = 0; dLo = 0
    lastPL = np.nan; lastPH = np.nan
    h1cnt = 0
    for i in range(3, n):
        k = lastH1[i]
        if k < 210:
            continue
        if day[i] != curDay:
            curDay = day[i]; dR = 0.0; dPk = 0.0; dTr = 0; dLo = 0
        # trend
        trend = 0
        if abs(e50[k] - e200[k]) >= gap * hATR[k]:
            if e50[k] > e200[k] and ((not slope) or e50[k] > e50[k - 1]):
                trend = 1
            elif e50[k] < e200[k] and ((not slope) or e50[k] < e50[k - 1]):
                trend = -1
        if p[31] > 0 and trend != 0:
            if trend == 1 and brkU[k] == 0: trend = 0
            elif trend == -1 and brkD[k] == 0: trend = 0
        if useH4 and trend != 0:
            q = lastH4[i]
            if q < 60:
                trend = 0
            elif trend == 1 and not (h4C[q] > h4e50[q] and h4e50[q] > h4e200[q]):
                trend = 0
            elif trend == -1 and not (h4C[q] < h4e50[q] and h4e50[q] < h4e200[q]):
                trend = 0
        # pivots (confirmés)
        j = i - sw
        if j - sw >= 0:
            isL = True; isH = True
            for m in range(j - sw, i + 1):
                if m != j:
                    if l[m] <= l[j]: isL = False
                    if h[m] >= h[j]: isH = False
            if isL: lastPL = l[j]
            if isH: lastPH = h[j]
        # ---------- sorties intrabar ----------
        closedNow = False
        if inT and i > ebar:
            d = tdir
            xo = o[i] * d; xh = h[i] if d == 1 else -l[i]; xl = l[i] if d == 1 else -h[i]; xc = c[i] * d
            xent = ent * d; xsl = csl * d; xpp = xent + partR * risk; xtp = xent + tpR * risk
            # chemin OHLC
            if abs(xh - xo) < abs(xo - xl):
                pts = (xo, xh, xl, xc)
            else:
                pts = (xo, xl, xh, xc)
            # gap à l'ouverture
            done = False
            if xo <= xsl:
                acc += rem * (xo - xent) / risk; rem = 0.0; done = True
            else:
                if (not part) and xo >= xpp:
                    acc += partPct * (xo - xent) / risk; rem -= partPct; part = True
                if xo >= xtp:
                    acc += rem * (xo - xent) / risk; rem = 0.0; done = True
            if not done:
                for s in range(3):
                    a = pts[s]; b = pts[s + 1]
                    if b > a:
                        if (not part) and a < xpp <= b:
                            acc += partPct * (xpp - xent) / risk; rem -= partPct; part = True
                        if a < xtp <= b:
                            acc += rem * (xtp - xent) / risk; rem = 0.0; done = True; break
                    elif b < a:
                        if b <= xsl < a:
                            acc += rem * (xsl - xent) / risk; rem = 0.0; done = True; break
            if done:
                closedNow = True
        if closedNow:
            r = acc - spread / risk
            res_R[nres] = r; res_bar[nres] = ebar; res_dir[nres] = tdir; res_tf[nres] = ttf; nres += 1
            dR += r; dPk = max(dPk, dR); dTr += 1
            if r < -0.01: dLo += 1
            inT = False
        # ---------- gestion à la clôture ----------
        if inT and i > ebar:
            d = tdir; xh = h[i] if d == 1 else -l[i]; xent = ent * d
            if beOn and (not be) and xh >= xent + beR * risk:
                be = True
                if csl * d < xent: csl = ent
            if part:
                if d == 1 and not np.isnan(lastPL):
                    cand = lastPL - slm * atrE[i]
                    if cand > csl and cand < c[i]: csl = cand
                if d == -1 and not np.isnan(lastPH):
                    cand = lastPH + slm * atrE[i]
                    if cand < csl and cand > c[i]: csl = cand
            rev = (d == 1 and e50[k] < e200[k]) or (d == -1 and e50[k] > e200[k])
            fri = nyClose and wd[i] == 4 and hour[i] >= 22
            if rev or fri:
                acc += rem * (c[i] * d - xent) / risk; rem = 0.0
                r = acc - spread / risk
                res_R[nres] = r; res_bar[nres] = ebar; res_dir[nres] = tdir; res_tf[nres] = ttf; nres += 1
                dR += r; dPk = max(dPk, dR); dTr += 1
                if r < -0.01: dLo += 1
                inT = False
        # ---------- FVG H1 ----------
        if newH1[i] and k >= 2:
            h1cnt += 1
            for f in range(MAXF):
                if fst[f] == 0 and ftf[f] == 60:
                    if (fdir[f] == 1 and hC[k] < fbot[f]) or (fdir[f] == -1 and hC[k] > ftop[f]):
                        fst[f] = 1
                    elif h1cnt - fid[f] >= lbH1:
                        fst[f] = 3
            ms = minFvg * hATR[k]
            body = abs(hC[k - 1] - hO[k - 1])
            dok = body >= disp * hATR[k]
            for dd in (1, -1):
                ok = False
                if dd == 1 and hL[k] > hH[k - 2] and hL[k] - hH[k - 2] >= ms and dok:
                    ok = True; tp_ = hL[k]; bt_ = hH[k - 2]
                if dd == -1 and hH[k] < hL[k - 2] and hL[k - 2] - hH[k] >= ms and dok:
                    ok = True; tp_ = hL[k - 2]; bt_ = hH[k]
                if ok:
                    for f in range(MAXF):
                        if fst[f] != 0:
                            fst[f] = 0; fdir[f] = dd; ftf[f] = 60; ftop[f] = tp_; fbot[f] = bt_
                            flvl[f] = tp_ - (tp_ - bt_) * retr if dd == 1 else bt_ + (tp_ - bt_) * retr
                            fid[f] = h1cnt; fcb[f] = i; farm[f] = False; ftouched[f] = False
                            break
        # ---------- FVG TF d'exécution ----------
        if useLTF:
            for f in range(MAXF):
                if fst[f] == 0 and ftf[f] == 15:
                    if (fdir[f] == 1 and c[i] < fbot[f]) or (fdir[f] == -1 and c[i] > ftop[f]):
                        fst[f] = 1
                    elif i - fid[f] >= lbE:
                        fst[f] = 3
            ms = minFvg * atrE[i]
            body = abs(c[i - 1] - o[i - 1]); dok = body >= disp * atrE[i]
            ok = False
            if trend == 1 and l[i] > h[i - 2] and l[i] - h[i - 2] >= ms and dok:
                ok = True; dd = 1; tp_ = l[i]; bt_ = h[i - 2]
            if trend == -1 and h[i] < l[i - 2] and l[i - 2] - h[i] >= ms and dok:
                ok = True; dd = -1; tp_ = l[i - 2]; bt_ = h[i]
            if ok:
                for f in range(MAXF):
                    if fst[f] != 0:
                        fst[f] = 0; fdir[f] = dd; ftf[f] = 15; ftop[f] = tp_; fbot[f] = bt_
                        flvl[f] = tp_ - (tp_ - bt_) * retr if dd == 1 else bt_ + (tp_ - bt_) * retr
                        fid[f] = i; fcb[f] = i; farm[f] = False; ftouched[f] = False
                        break
        # ---------- armement ----------
        for f in range(MAXF):
            if fst[f] == 0 and i > fcb[f]:
                if farm[f] and i - farmb[f] > cwin:
                    farm[f] = False
                    if firstTouch:
                        fst[f] = 3
                        continue
                tch = l[i] <= flvl[f] if fdir[f] == 1 else h[i] >= flvl[f]
                if farm[f]:
                    fext[f] = min(fext[f], l[i]) if fdir[f] == 1 else max(fext[f], h[i])
                elif tch:
                    farm[f] = True; farmb[f] = i; fext[f] = l[i] if fdir[f] == 1 else h[i]
        # ---------- entrée ----------
        stopped = dLo >= maxLoss or (dTr >= maxTr and dR <= 0) or (protect > 0 and dPk > 0 and dR < dPk * protect)
        inSess = sA <= hour[i] < sB
        if (not inT) and trend != 0 and inSess and not stopped:
            hi3 = h[i - confLen:i].max(); lo3 = l[i - confLen:i].min()
            best = -1; bestSL = 0.0; bestCb = -1
            for f in range(MAXF):
                if fst[f] == 0 and farm[f] and fdir[f] == trend and fcb[f] > bestCb:
                    d = fdir[f]
                    conf = (c[i] > o[i] and c[i] > hi3) if d == 1 else (c[i] < o[i] and c[i] < lo3)
                    if conf and strong:
                        rng = h[i] - l[i]
                        conf = rng > 0 and abs(c[i] - o[i]) >= 0.4 * rng and ((c[i] - l[i] >= 0.6 * rng) if d == 1 else (h[i] - c[i] >= 0.6 * rng))
                    if conf and reclaim:
                        conf = (c[i] > flvl[f]) if d == 1 else (c[i] < flvl[f])
                    if not conf:
                        continue
                    sl = (min(fbot[f], fext[f]) - slm * atrE[i]) if d == 1 else (max(ftop[f], fext[f]) + slm * atrE[i])
                    if minStop > 0 and (c[i] - sl) * d < minStop * atrE[i]:
                        sl = c[i] - d * minStop * atrE[i]
                    rk = (c[i] - sl) * d
                    ok = rk > 0
                    if ok and maxStop > 0:
                        ok = rk <= maxStop * hATR[k]
                    if ok and room > 0:
                        tgt = c[i] + d * room * rk
                        for g in range(MAXF):
                            if fst[g] == 0 and fdir[g] == -d:
                                edge = fbot[g] if d == 1 else ftop[g]
                                if (edge - c[i]) * d > 0 and (tgt - edge) * d > 0:
                                    ok = False; break
                    if ok:
                        best = f; bestSL = sl; bestCb = fcb[f]
            if best >= 0:
                fst[best] = 2
                inT = True; tdir = fdir[best]; ent = c[i]; csl = bestSL; risk = abs(c[i] - bestSL)
                be = False; part = False; ebar = i; rem = 1.0; acc = 0.0; ttf = ftf[best]
    return res_R[:nres], res_bar[:nres], res_dir[:nres], res_tf[:nres]

def brk(d, L, W):
    c = pd.Series(d["hC"])
    up = (c >= c.rolling(L).max()).astype(int).rolling(W, min_periods=1).max().fillna(0).values.astype(np.int64)
    dn = (c <= c.rolling(L).min()).astype(int).rolling(W, min_periods=1).max().fillna(0).values.astype(np.int64)
    return up, dn

SYMS = list(SPREAD.keys())
_cache = {}

def backtest(params, syms=SYMS):
    p = vec({**BASE, **params})
    rows = []
    for s in syms:
        if s not in _cache: _cache[s] = load(s)
        d = _cache[s]
        R, bar, dr, tf = run(d["o"], d["h"], d["l"], d["c"], d["hour"], d["day"], d["wd"], d["lastH1"], d["newH1"],
                             d["hO"], d["hH"], d["hL"], d["hC"], d["hATR"], d["e50"], d["e200"], d["lastH4"], d["h4C"],
                             d["h4e50"], d["h4e200"], d["atrE"], float(SPREAD[s]), p, *brk(d, int(p[32]), int(p[33])))
        rows.append(pd.DataFrame({"sym": s, "R": R, "year": d["year"][bar], "dir": dr, "tf": tf}))
    return pd.concat(rows, ignore_index=True)

def stats(df):
    if len(df) == 0: return dict(n=0)
    R = df.R.values; eq = np.cumsum(R); dd = (np.maximum.accumulate(np.concatenate([[0], eq]))[1:] - eq).max()
    w = R[R > 0.01].sum(); lo = -R[R < -0.01].sum()
    return dict(n=len(R), win=round((R > 0.01).mean() * 100, 1), expR=round(R.mean(), 3), totR=round(R.sum(), 1),
                pf=round(w / lo, 2) if lo > 0 else np.inf, maxDD=round(dd, 1))

def report(name, params):
    df = backtest(params)
    a = stats(df); ins = stats(df[df.year <= 2017]); oos = stats(df[df.year >= 2018])
    pos = (df.groupby("sym").R.sum() > 0).sum()
    print(f"{name:28s} N={a['n']:5d} win={a.get('win')}% E={a.get('expR')}R tot={a.get('totR')} PF={a.get('pf')} DD={a.get('maxDD')} "
          f"| IS E={ins.get('expR')} PF={ins.get('pf')} | OOS E={oos.get('expR')} PF={oos.get('pf')} n={oos.get('n')} | sym+ {pos}/12", flush=True)
    return df
