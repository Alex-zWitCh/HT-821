import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sim_gpsim import run_scenario, measure_pwm

COD = sys.argv[1] if len(sys.argv) > 1 else "build/firmware.cod"

fails = []

def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + (("  " + detail) if detail else ""))
    if not cond:
        fails.append(name)

def d1_at(rows, t):
    for r in rows:
        if r["t"] == t:
            return r
    raise KeyError(t)

def distinct(rows, key):
    out = []
    for r in rows:
        v = r[key]
        if not out or out[-1][0] != v:
            out.append((v, r["t"]))
    return out

# A: single click on -> 50%, single click -> off
rows = run_scenario(COD,
    [(600000,0),(750000,1),(1600000,0),(1750000,1)], [], [400,1200,2000,2400])
check("A1 off before click", d1_at(rows,400)["d1"]==0x00 and d1_at(rows,400)["d2"]==0)
check("A2 single click -> 50%", d1_at(rows,1200)["d1"]==0x40)
check("A3 still 50% before 2nd resolves", d1_at(rows,2000)["d1"]==0x40)
check("A4 repeat click -> off", d1_at(rows,2400)["d1"]==0x00)

# B: double click -> 100%
rows = run_scenario(COD,
    [(600000,0),(750000,1),(900000,0),(1050000,1)], [], [500,1300])
check("B1 double click -> 100%", d1_at(rows,500)["d1"]==0 and d1_at(rows,1300)["d1"]==0x80)

# C: hold on ON channel -> 2..100% stepping, ~800 ms per level
rows = run_scenario(COD,
    [(600000,0),(750000,1),(1500000,0),(6200000,1)], [], list(range(500,6700,50)))
seq = distinct(rows,"d1")
vals = [v for v,t in seq]
check("C1 stepping levels", vals==[0x00,0x40,0x03,0x1C,0x35,0x4E,0x67,0x80],
      str([(hex(v),t) for v,t in seq]))
step_ts = [t for v,t in seq if v in (0x03,0x1C,0x35,0x4E,0x67,0x80)]
deltas = [step_ts[i]-step_ts[i-1] for i in range(1,len(step_ts))]
check("C2 ~800 ms per step", all(700<=d<=900 for d in deltas), str(deltas))

# D: hold from off enters GP1; release/hold in GP1 ignored; short press exits
rows = run_scenario(COD,
    [(600000,0),(1300000,1),(3000000,0),(3150000,1)],
    [(1800000,0),(2500000,1)], [500,1200,2000,2600,3200])
check("D1 start normal", d1_at(rows,500)["mode"]==0 and d1_at(rows,500)["gp1"]==0)
check("D2 hold enters GP1", d1_at(rows,1200)["mode"]==1 and d1_at(rows,1200)["gp1"]==1)
check("D3 release of entry-hold ignored", d1_at(rows,2000)["mode"]==1)
check("D4 hold while GP1 ignored", d1_at(rows,2600)["mode"]==1 and d1_at(rows,2600)["gp1"]==1)
check("D5 short click exits GP1", d1_at(rows,3200)["mode"]==0 and d1_at(rows,3200)["gp1"]==0)

# D2: enter with B2 hold, exit with B2 short click
rows = run_scenario(COD, [], [(600000,0),(1300000,1),(2000000,0),(2150000,1)],
                    [500,1200,2200])
check("D2a B2 hold enters GP1", d1_at(rows,1200)["mode"]==1 and d1_at(rows,1200)["gp1"]==1)
check("D2b B2 short exits GP1", d1_at(rows,2200)["mode"]==0 and d1_at(rows,2200)["gp1"]==0)

# E: LED2 single click; hold of the off channel ignored while other is on; LED2 stepping
rows = run_scenario(COD,
    [(1500000,0),(2100000,1)],
    [(600000,0),(750000,1),(2700000,0),(5400000,1)],
    [1100,2300,3300,4100,4900,5300])
check("E1 B2 click -> LED2 50%", d1_at(rows,1100)["d2"]==0x40 and d1_at(rows,1100)["d1"]==0)
r = d1_at(rows,2300)
check("E2 hold off-channel ignored", r["d1"]==0 and r["d2"]==0x40 and r["mode"]==0 and r["gp1"]==0)
check("E3 B2 hold -> 2%", d1_at(rows,3300)["d2"]==0x03)
check("E4 LED2 step 2", d1_at(rows,4100)["d2"]==0x1C)
check("E5 LED2 step 3", d1_at(rows,4900)["d2"]==0x35)
check("E6 LED2 stable after release", d1_at(rows,5300)["d2"]==0x35 and d1_at(rows,5300)["d1"]==0)

# P: PWM waveform
def pwm_stats(tr):
    ev = tr[:-1]
    highs=[]; hs=[c for c,l in ev if l==1]
    for i in range(1,len(ev)):
        if ev[i][1]==0 and ev[i-1][1]==1:
            highs.append(ev[i][0]-ev[i-1][0])
    per=[hs[i]-hs[i-1] for i in range(1,len(hs))]
    return highs, per

tr = measure_pwm(COD, [], [], 500, 600)
check("P0 off = pin low constant", tr[-1][1]==0 and len(tr)-1==0)
tr = measure_pwm(COD, [(600000,0),(750000,1)], [], 1500, 1520)
hi,per = pwm_stats(tr)
check("P1 50% high ticks ~957", hi and all(940<=x<=975 for x in hi), str(hi[:3]))
check("P2 PWM freq > 450 Hz", per and all(1000000.0/p>450 for p in per),
      "avg %.1f Hz" % (1000000.0/(sum(per)/len(per))))
tr = measure_pwm(COD, [(600000,0),(750000,1),(900000,0),(1050000,1)], [], 1500, 1600)
check("P3 100% = constant high", tr[-1][1]==1 and len(tr)-1==0)
tr = measure_pwm(COD, [(600000,0),(750000,1),(1500000,0),(6200000,1)], [], 2300, 2400)
hi,per = pwm_stats(tr)
check("P4 2% high ticks ~42", hi and all(35<=x<=50 for x in hi), str(hi[:3]))
check("P5 2% freq > 450 Hz", per and all(1000000.0/p>450 for p in per),
      "avg %.1f Hz" % (1000000.0/(sum(per)/len(per))))
tr = measure_pwm(COD, [], [(600000,0),(750000,1)], 1500, 1520, bit=0)
hi,per = pwm_stats(tr)
check("P6 LED2 50% PWM works", hi and all(940<=x<=975 for x in hi) and per,
      "avg %.1f Hz" % (1000000.0/(sum(per)/len(per))))

print()
if fails:
    print("FAILED: %d" % len(fails))
    sys.exit(1)
print("ALL TESTS PASSED")
