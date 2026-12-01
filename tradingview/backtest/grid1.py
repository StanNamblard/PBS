from sim import *
V = {
 'base': {},
 'H1 seul': dict(useLTF=0),
 'pente EMA': dict(slope=1),
 'H4 aligné': dict(h4=1),
 'disp 0.5': dict(disp=0.5), 'disp 1.0': dict(disp=1.0),
 'retr 30': dict(retr=30), 'retr 70': dict(retr=70), 'retr 100': dict(retr=100),
 'firstTouch': dict(firstTouch=1), 'reclaim': dict(reclaim=1),
 'minStop 1.5': dict(minStop=1.5), 'minStop 2.5': dict(minStop=2.5),
 'maxStop 1.0': dict(maxStop=1.0), 'maxStop 3': dict(maxStop=3),
 'room 0': dict(room=0), 'room 3': dict(room=3),
 'strong 0': dict(strong=0),
 'BE off': dict(beOn=0), 'BE 1.5': dict(beR=1.5),
 'partiel off': dict(partPct=0.0001, partR=99),
 'TP 3': dict(tpR=3), 'TP 10': dict(tpR=10),
 'sess 9-13': dict(sessA=9, sessB=13), 'sess 9-18': dict(sessA=9, sessB=18), 'sess 14-19': dict(sessA=14, sessB=19),
 'gap 0.5': dict(gap=0.5), 'minFvg 0.5': dict(minFvg=0.5),
 'cwin 4': dict(cwin=4), 'cwin 16': dict(cwin=16), 'confLen 5': dict(confLen=5), 'confLen 1': dict(confLen=1),
}
for k, v in V.items(): report(k, v)
