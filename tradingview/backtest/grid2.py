from sim import *
W = dict(minStop=2.5, maxStop=3)
V = {
 'base': {},
 'brk50/10': dict(brk=1), 'brk20/5': dict(brk=1, brkLen=20, brkWin=5), 'brk100/20': dict(brk=1, brkLen=100, brkWin=20),
 'wide (min2.5 max3)': W,
 'wide+brk50/10': {**W, 'brk': 1},
 'wide+firstT+sess9-13': {**W, 'firstTouch': 1, 'sessA': 9, 'sessB': 13},
 'wide+brk+firstT': {**W, 'brk': 1, 'firstTouch': 1},
 'wide+brk+firstT+H1': {**W, 'brk': 1, 'firstTouch': 1, 'useLTF': 0},
 'wide+brk+firstT+BEoff': {**W, 'brk': 1, 'firstTouch': 1, 'beOn': 0},
 'wide+brk+H4': {**W, 'brk': 1, 'h4': 1},
 'minStop 4 max 4': dict(minStop=4, maxStop=4),
 'minStop 4 max4 +brk': dict(minStop=4, maxStop=4, brk=1),
}
for k, v in V.items(): report(k, v)
