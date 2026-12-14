import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from sim_gpsim import (run_scenario, measure_pwm, pwm_stats, G, make_stim)

COD = sys.argv[1] if len(sys.argv) > 1 else "build/sleep.cod"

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
        g.cmd("break c 1000000")      # safety: 1 s
        g.cmd("run")
        return g.cycle()
    finally:
        g.close()

# S1: the all-off device must actually execute SLEEP (label sleep_now).
c = sleep_entry_cycle(COD)
check("S1 off state reaches SLEEP", c < 20000, "cycle=%d" % c)

# S2..S7: wake by short click, then on-state long press -> fixed 3%, no stepping.
rows = run_scenario(COD,
    [(1000000,0),(1150000,1),(2300000,0),(4000000,1)], [],
    [100,1200,1600,3000,3300,4200],
    btn2_bit=1, status_bit=2, extra_breaks=("sleep_now",))
check("S2 asleep / all off at startup",
      at(rows,100)["d1"]==0 and at(rows,100)["d2"]==0 and at(rows,100)["mode"]==0
      and at(rows,100)["status"]==0)
check("S3 wake click still pending at 1.2 s", at(rows,1200)["d1"]==0x00)
check("S4 wake click -> LED1 50%", at(rows,1600)["d1"]==0x40)
check("S5 on-state hold is 800 ms (not yet at 3.0 s)", at(rows,3000)["d1"]==0x40)
check("S6 long press -> fixed ~3% level", at(rows,3300)["d1"]==0x04,
      "0x%02X" % at(rows,3300)["d1"])
check("S7 no stepping after 3%", at(rows,4200)["d1"]==0x04,
      "0x%02X" % at(rows,4200)["d1"])

# S8: button 2 lives on GP1 now and can wake the part.
rows = run_scenario(COD, [], [(1000000,0),(1150000,1)],
    [100,1600], btn2_bit=1, status_bit=2, extra_breaks=("sleep_now",))
check("S8 B2 on GP1 wakes and toggles LED2",
      at(rows,1600)["d2"]==0x40 and at(rows,1600)["d1"]==0 and at(rows,1600)["status"]==0)

# S9: hold from off -> status mode on GP2; short B2 exits; holds in status ignored.
rows = run_scenario(COD,
    [(1000000,0),(2000000,1)],
    [(2300000,0),(2450000,1)],
    [100,1900,2100,2600], btn2_bit=1, status_bit=2, extra_breaks=("sleep_now",))
check("S9a hold from off -> status LED on GP2",
      at(rows,1900)["mode"]==1 and at(rows,1900)["status"]==1)
check("S9b release of entry-hold ignored",
      at(rows,2100)["mode"]==1 and at(rows,2100)["status"]==1)
check("S9c B2 short click exits status mode",
      at(rows,2600)["mode"]==0 and at(rows,2600)["status"]==0)

# S10: PWM still works after a wake reset (GP5 and GP0).
def pwm_ok(name, tr):
    hi, per = pwm_stats(tr)
    ok = bool(hi) and all(940 <= x <= 975 for x in hi) and bool(per) and all(1000000.0/p > 450 for p in per)
    extra = ""
    if per:
        extra = "high~%.0f, %.1f Hz" % (sum(hi)/len(hi), 1000000.0/(sum(per)/len(per)))
    check(name, ok, extra)

tr = measure_pwm(COD, [(1000000,0),(1150000,1)], [], 1600, 1620, bit=5, btn2_bit=1)
pwm_ok("S10a LED1 50% PWM after wake", tr)
tr = measure_pwm(COD, [], [(1000000,0),(1150000,1)], 1600, 1620, bit=0, btn2_bit=1)
pwm_ok("S10b LED2 50% PWM after wake", tr)

print()
if fails:
    print("FAILED: %d" % len(fails))
    sys.exit(1)
print("ALL SLEEP-VARIANT TESTS PASSED")
