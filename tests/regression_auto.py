import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sim_gpsim import run_scenario, G, make_stim

# Build with -DOPT_TIMER_TEST=1: one tick == one "second", SEC_MAX=2, so
# one firmware minute = 2 ticks (~7.8 ms simulated) and 20 h = ~9.4 s.
COD = sys.argv[1] if len(sys.argv) > 1 else "build/auto_test.cod"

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

def sleep_entry_cycle(cod):
    g = G(timeout=20)
    try:
        g.cmd("load " + cod)
        g.cmd("node n3"); g.cmd("node n2")
        g.cmd(make_stim([], "s3")); g.cmd(make_stim([], "s2"))
        g.cmd("attach n3 gpio3 s3"); g.cmd("attach n2 gpio1 s2")
        g.cmd("break e sleep_now")
        g.cmd("break c 1000000")
        g.cmd("run")
        return g.cycle()
    finally:
        g.close()

KW = dict(btn2_bit=1, red_bit=2, extra_breaks=("sleep_now",))

# A1: off state still reaches SLEEP.
c = sleep_entry_cycle(COD)
check("A1 off state reaches SLEEP", c < 20000, "cycle=%d" % c)

# A2: 100% -> 3% after 60 (test) minutes.
rows = run_scenario(COD,
    [(600000,0),(750000,1),(900000,0),(1050000,1)], [],
    [500,1200,2000], **KW)
check("A2a asleep/off at startup", at(rows,500)["d1"]==0 and at(rows,500)["mode"]==0)
check("A2b double click -> 100%", at(rows,1200)["d1"]==0x80,
      "0x%02X" % at(rows,1200)["d1"])
check("A2c 100% -> 3% after 1 h", at(rows,2000)["d1"]==0x04,
      "0x%02X" % at(rows,2000)["d1"])

# A3: 50% -> 3% after 120 (test) minutes.
rows = run_scenario(COD, [(600000,0),(750000,1)], [],
    [500,1300,2600], **KW)
check("A3a single click -> 50%", at(rows,1300)["d1"]==0x40,
      "0x%02X" % at(rows,1300)["d1"])
check("A3b 50% -> 3% after 2 h", at(rows,2600)["d1"]==0x04,
      "0x%02X" % at(rows,2600)["d1"])

# A4: 3% -> off/SLEEP after 20 h.  Get 50% first, then hold to 3%.
rows = run_scenario(COD,
    [(600000,0),(750000,1),(2000000,0),(3200000,1)], [],
    [500,1300,3000,14000], **KW)
check("A4a 50% before hold", at(rows,1300)["d1"]==0x40)
check("A4b hold -> 3%", at(rows,3000)["d1"]==0x04,
      "0x%02X" % at(rows,3000)["d1"])
check("A4c 3% -> off after 20 h", at(rows,14000)["d1"]==0 and at(rows,14000)["mode"]==0,
      "d1=0x%02X" % at(rows,14000)["d1"])

# A5: red-light -> off/SLEEP after 20 h (hold from off).
rows = run_scenario(COD, [(600000,0),(2000000,1)], [],
    [500,1600,13000], **KW)
check("A5a red-light on", at(rows,1600)["mode"]==1 and at(rows,1600)["red"]==1)
check("A5b red-light -> off after 20 h",
      at(rows,13000)["mode"]==0 and at(rows,13000)["red"]==0
      and at(rows,13000)["d1"]==0 and at(rows,13000)["d2"]==0)

# A6: switching 50% -> 100% must reset the timer.  Without the reset the
# accumulated 50% minutes would already exceed the 60-minute 100% threshold.
rows = run_scenario(COD,
    [(600000,0),(750000,1),
     (1500000,0),(1600000,1),(1700000,0),(1800000,1)], [],
    [1300,2150,2700], **KW)
check("A6a 50% before re-arm", at(rows,1300)["d1"]==0x40)
check("A6b 100% timer restarted (still 100% at 2.15 s)",
      at(rows,2150)["d1"]==0x80, "0x%02X" % at(rows,2150)["d1"])
check("A6c then 100% -> 3% on its own 1 h", at(rows,2700)["d1"]==0x04,
      "0x%02X" % at(rows,2700)["d1"])

print()
if fails:
    print("FAILED: %d" % len(fails))
    sys.exit(1)
print("ALL AUTO-VARIANT TESTS PASSED")
