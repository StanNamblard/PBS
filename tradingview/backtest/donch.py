from sim import *
import numba as nb
@nb.njit(cache=True)
def run_d(o,h,l,c,atr,e50,e200,hour,N,X,stopA,spread,sessA,sessB):
    n=len(c); out=[]; yrs=[]
    inT=False; d=0; ent=0.0; sl=0.0; risk=0.0; eb=0
    for i in range(max(N,X)+201,n):
        if inT:
            xo=o[i]*d; xsl=sl*d
            xl=(l[i] if d==1 else -h[i])
            done=False; px=0.0
            if xo<=xsl: px=o[i]; done=True
            elif xl<=xsl: px=sl; done=True
            if done:
                out.append((px-ent)*d/risk-spread/risk); yrs.append(i); inT=False
            else:
                # sortie canal opposé X barres (à la clôture)
                lo=l[i-X:i].min(); hi=h[i-X:i].max()
                if (d==1 and c[i]<lo) or (d==-1 and c[i]>hi):
                    out.append((c[i]-ent)*d/risk-spread/risk); yrs.append(i); inT=False
                else:
                    # trailing chandelier
                    ns = c[i]-d*stopA*atr[i]
                    if (ns-sl)*d>0: sl=ns
        if not inT and sessA<=hour[i]<sessB:
            hi=h[i-N:i].max(); lo=l[i-N:i].min()
            if c[i]>hi and e50[i]>e200[i]: d=1
            elif c[i]<lo and e50[i]<e200[i]: d=-1
            else: continue
            inT=True; ent=c[i]; risk=stopA*atr[i]; sl=ent-d*risk; eb=i
    return np.array(out), np.array(yrs)

def bt(N=20,X=10,stopA=2.0,sessA=0,sessB=24):
    rows=[]
    for s in SYMS:
        d=load(s)
        hourH=pd.DatetimeIndex(pd.read_csv(f"{DATA}/{s}/{s}m15.csv",usecols=[0],parse_dates=[0]).iloc[:,0]).floor('1h').unique().hour.values if False else None
        R,idx=run_d(d['hO'],d['hH'],d['hL'],d['hC'],d['hATR'],d['e50'],d['e200'],np.full(len(d['hC']),12),N,X,stopA,float(SPREAD[s]),sessA,sessB)
        # année approx via position relative
        yrs=2012+ (idx/len(d['hC']))*9.4
        rows.append(pd.DataFrame({'sym':s,'R':R,'year':yrs.astype(int)}))
    df=pd.concat(rows); return df
if __name__=="__main__":
  for N,X,sa in [(20,10,2.0),(50,20,2.0),(50,20,3.0),(100,50,3.0)]:
      df=bt(N,X,sa); a=stats(df); i=stats(df[df.year<=2017]); o=stats(df[df.year>=2018])
      print(f"Donchian H1 {N}/{X} stop{sa}ATR: N={a['n']} win={a['win']}% E={a['expR']} tot={a['totR']} PF={a['pf']} DD={a['maxDD']} | IS E={i['expR']} | OOS E={o['expR']} | sym+ {(df.groupby('sym').R.sum()>0).sum()}/12")
