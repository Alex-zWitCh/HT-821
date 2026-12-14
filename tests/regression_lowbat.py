import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sim_gpsim import run_scenario

# LOWBAT test build: -DOPT_TIMER_TEST (one tick == one "second", MIN_MAX=5),
# so 1 h = 120 ticks ~= 0.47 s, 2 h = 240 ticks, 20 h = 2400 ticks.
COD = sys.argv[1] if len(sys.argv) > 1 else "build/lowbat_test.cod"

fails = []

def check(name, cond, detail=""):
    print(("PASS " if cond else "FAIL ") + name + (("  " + detail) if detail else ""))
    if not cond:
        fails.append(name)

def at(rows, t):
    for r in rows:
        if r["t"] == t:
            return r
    raise KeyError(t)

KW = dict(btn2_bit=1, red_bit=2, extra_breaks=("sleep_now",))

# L1: GP4 high (supply OK) -> normal 100% behaviour, not clamped.
rows = run_scenario(COD,
    [(600000,0),(750000,1),(900000,0),(1050000,1)], [],
    [500,1200], gp4_events=[], **KW)
check("L1a asleep/off at startup", at(rows,500)["d1"]==0 and at(rows,500)["mode"]==0)
check("L1b GP4 high: double click -> 100%", at(rows,1200)["d1"]==0x80,
      "0x%02X" % at(rows,1200)["d1"])

# L2: GP4 low from start -> all 50%/100% activations become 3%.
LOW = [(1,0)]
rows = run_scenario(COD,
    [(600000,0),(750000,1),(900000,0),(1050000,1),      # double click
     (1600000,0),(1750000,1),                           # single click (off)
     (2800000,0),(2950000,1)],                          # single click (on)
    [], [500,1200,2400,3600], gp4_events=LOW, **KW)
check("L2a low GP4: double click -> 3%", at(rows,1200)["d1"]==0x04,
      "0x%02X" % at(rows,1200)["d1"])
check("L2b single click still turns off", at(rows,2400)["d1"]==0x00)
check("L2c low GP4: single click -> 3%", at(rows,3600)["d1"]==0x04,
      "0x%02X" % at(rows,3600)["d1"])

# L3: battery goes low while already at 100% -> clamp to 3% before the 1 h
# timeout would have fired.
rows = run_scenario(COD,
    [(600000,0),(750000,1),(900000,0),(1050000,1)], [],
    [500,1150,1350], gp4_events=[(1200000,0)], **KW)
check("L3a still 100% before GP4 goes low", at(rows,1150)["d1"]==0x80,
      "0x%02X" % at(rows,1150)["d1"])
check("L3b GP4 low clamps 100% -> 3%", at(rows,1350)["d1"]==0x04,
      "0x%02X" % at(rows,1350)["d1"])

# L4a: low battery from start -> red-light must not turn on.
rows = run_scenario(COD, [(600000,0),(2000000,1)], [],
    [500,1600], gp4_events=LOW, **KW)
check("L4a low GP4: red-light disabled",
      at(rows,1600)["mode"]==0 and at(rows,1600)["red"]==0)

# L4b: red-light on, then GP4 goes low -> red is turned off.
rows = run_scenario(COD, [(600000,0),(2000000,1)], [],
    [1700,2700], gp4_events=[(2500000,0)], **KW)
check("L4b red-light on while supply OK",
      at(rows,1700)["mode"]==1 and at(rows,1700)["red"]==1)
check("L4c GP4 low turns red off",
      at(rows,2700)["mode"]==0 and at(rows,2700)["red"]==0)

# L5: clamped 3% still times out to off/SLEEP after 20 h.
rows = run_scenario(COD, [(600000,0),(750000,1)], [],
    [500,1200,12000], gp4_events=LOW, **KW)
check("L5a low GP4: single click -> 3%", at(rows,1200)["d1"]==0x04,
      "0x%02X" % at(rows,1200)["d1"])
check("L5b 3% -> off after 20 h", at(rows,12000)["d1"]==0
      and at(rows,12000)["mode"]==0,
      "d1=0x%02X" % at(rows,12000)["d1"])

print()
if fails:
    print("FAILED: %d" % len(fails))
    sys.exit(1)
print("ALL LOWBAT-VARIANT TESTS PASSED")
