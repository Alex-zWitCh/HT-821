import os, pty, tty, select, subprocess, time, re, sys, json

GPSIM = "/opt/homebrew/bin/gpsim"
PROMPT = "**gpsim>"

class G:
    def __init__(self, timeout=120.0):
        self.timeout = timeout
        self.master, slave = pty.openpty()
        tty.setraw(slave)
        self.proc = subprocess.Popen([GPSIM, "-i"], stdin=slave, stdout=slave,
                                     stderr=slave, close_fds=True)
        os.close(slave)
        self.buf = ""
        self._read()
    def _read(self):
        deadline = time.time() + self.timeout
        while PROMPT not in self.buf:
            r = deadline - time.time()
            if r <= 0:
                raise RuntimeError("timeout; buf=%r" % self.buf[-400:])
            rr,_,_ = select.select([self.master], [], [], min(r, 0.5))
            if not rr: continue
            try: chunk = os.read(self.master, 65536)
            except OSError: chunk = b""
            if not chunk: break
            self.buf += chunk.decode("utf-8","replace")
        i = self.buf.find(PROMPT)
        out, self.buf = self.buf[:i], self.buf[i+len(PROMPT):]
        return out
    def cmd(self, line):
        os.write(self.master, (line+"\n").encode())
        return self._read()
    def reg(self, addr):
        out = self.cmd("reg(0x%02X)" % addr)
        m = re.search(r"=\s*0x([0-9A-Fa-f]+)", out)
        if not m:
            raise RuntimeError("reg read failed: %r" % out[-200:])
        return int(m.group(1),16)
    def cycle(self):
        out = self.cmd("break")
        m = re.search(r"Current Cycle\s+([0-9A-Fa-f]+)", out)
        if not m:
            raise RuntimeError("cycle read failed: %r" % out[-200:])
        return int(m.group(1),16)
    def close(self):
        try:
            os.write(self.master, b"quit\n")
            time.sleep(0.2)
            try: self.proc.wait(timeout=3)
            except Exception: self.proc.kill()
        except OSError:
            pass
        try: os.close(self.master)
        except OSError: pass

def make_stim(events, name):
    # events: list of (cycle, level)  level 1=released, 0=pressed
    if not events:
        events = [(1, 1)]
    ev = ",".join("%d,%d" % (c, v) for c, v in events)
    return ("stimulus asynchronous_stimulus initial_state 1 start_cycle 0 "
            "period 100000000 {%s} name %s end" % (ev, name))

def run_scenario(cod, b1_events, b2_events, samples_ms):
    g = G()
    try:
        g.cmd("load " + cod)
        g.cmd("node n3"); g.cmd("node n2")
        g.cmd(make_stim(b1_events, "s3"))
        g.cmd(make_stim(b2_events, "s2"))
        g.cmd("attach n3 gpio3 s3")
        g.cmd("attach n2 gpio2 s2")
        for ms in samples_ms:
            g.cmd("break c %d" % (ms*1000))
        rows = []
        for ms in samples_ms:
            out = g.cmd("run")
            if "cycle break" not in out:
                raise RuntimeError("no break at %dms: %r" % (ms, out[-200:]))
            d1 = g.reg(0x07); d2 = g.reg(0x08); md = g.reg(0x0D); gp = g.reg(0x06)
            rows.append(dict(t=ms, d1=d1, d2=d2, mode=md, gp1=(gp>>1)&1))
        return rows
    finally:
        g.close()

def show(name, rows):
    print("=== %s ===" % name)
    prev = None
    for r in rows:
        cur = (r["d1"], r["d2"], r["mode"], r["gp1"])
        if cur != prev:
            print("  t=%4dms d1=0x%02X d2=0x%02X mode=%d gp1=%d" %
                  (r["t"], r["d1"], r["d2"], r["mode"], r["gp1"]))
            prev = cur

def measure_pwm(cod, b1_events, b2_events, start_ms, end_ms, bit=5):
    g = G()
    try:
        g.cmd("load " + cod)
        g.cmd("node n3"); g.cmd("node n2")
        g.cmd(make_stim(b1_events, "s3"))
        g.cmd(make_stim(b2_events, "s2"))
        g.cmd("attach n3 gpio3 s3"); g.cmd("attach n2 gpio2 s2")
        g.cmd("break c %d" % (start_ms*1000))
        g.cmd("run")
        g.cmd("break ch gpio")
        g.cmd("break c %d" % (end_ms*1000))
        tr = []
        for _ in range(2000):
            out = g.cmd("run")
            cyc = g.cycle()
            lvl = (g.reg(0x06) >> bit) & 1
            tr.append((cyc, lvl))
            if cyc >= end_ms*1000:
                break
        return tr
    finally:
        g.close()

def report_pwm(name, tr):
    # keep transitions strictly before the final end marker
    ev = [t for t in tr[:-1]]
    highs = []
    periods = []
    for i in range(1, len(ev)):
        if ev[i][1] == 0 and ev[i-1][1] == 1:
            highs.append(ev[i][0]-ev[i-1][0])
        if ev[i][1] == 1 and ev[i-1][1] == 0:
            pass
    hi_starts = [c for c,l in ev if l==1]
    lo_starts = [c for c,l in ev if l==0]
    for i in range(1,len(hi_starts)):
        periods.append(hi_starts[i]-hi_starts[i-1])
    print("=== %s ===" % name)
    print("  transitions:", len(ev), "final pin level:", tr[-1][1])
    if highs:
        print("  high ticks: min=%d max=%d avg=%.1f" % (min(highs),max(highs),sum(highs)/len(highs)))
    if periods:
        print("  period: min=%d max=%d avg=%.1f -> %.1f Hz" %
              (min(periods),max(periods),sum(periods)/len(periods), 1000000.0/(sum(periods)/len(periods))))

if __name__ == "__main__":
    cod = sys.argv[1] if len(sys.argv) > 1 else "build/firmware.cod"
    which = sys.argv[2] if len(sys.argv) > 2 else "all"

    if which in ("all","A"):
        b1 = [(600000,0),(750000,1),(1600000,0),(1750000,1)]
        b2 = []
        rows = run_scenario(cod, b1, b2, [t for t in range(300,2400,100)])
        show("A single click on/off LED1", rows)

    if which in ("all","B"):
        b1 = [(600000,0),(750000,1),(900000,0),(1050000,1)]
        rows = run_scenario(cod, b1, [], [t for t in range(300,1700,100)])
        show("B double click LED1 -> 100%", rows)

    if which in ("all","C"):
        b1 = [(600000,0),(750000,1),(1500000,0),(6200000,1)]
        samp = list(range(500,6700,50))
        rows = run_scenario(cod, b1, [], samp)
        show("C hold on LED1 -> 2%..100% stepping", rows)

    if which in ("all","D"):
        b1 = [(600000,0),(1300000,1),(3000000,0),(3150000,1)]
        b2 = [(1800000,0),(2500000,1)]
        samp = [500,900,1200,1600,2000,2400,2800,3200,3600]
        rows = run_scenario(cod, b1, b2, samp)
        show("D GP1: hold-enter, hold-ignored, click-exit", rows)

    if which in ("all","E"):
        b1 = [(1500000,0),(2100000,1)]
        b2 = [(600000,0),(750000,1),(2700000,0),(5400000,1)]
        samp = list(range(500,5700,50))
        rows = run_scenario(cod, b1, b2, samp)
        show("E LED2 click, hold-other ignored, LED2 stepping", rows)

    if which in ("all","D2"):
        b2 = [(600000,0),(1300000,1),(2000000,0),(2150000,1)]
        samp = [500,900,1200,1600,2200,2600]
        rows = run_scenario(cod, [], b2, samp)
        show("D2 enter GP1 (B2 hold), exit (B2 short)", rows)

    if which in ("all","P"):
        report_pwm("P off (GP5 should stay low)",
                   measure_pwm(cod, [], [], 500, 600))
        report_pwm("P single click = 50%",
                   measure_pwm(cod, [(600000,0),(750000,1)], [], 1500, 1520))
        report_pwm("P double click = 100% (should stay high)",
                   measure_pwm(cod, [(600000,0),(750000,1),(900000,0),(1050000,1)], [], 1500, 1600))
        report_pwm("P hold level = 2% (duty=3)",
                   measure_pwm(cod, [(600000,0),(750000,1),(1500000,0),(6200000,1)], [], 2300, 2400))
        report_pwm("P LED2 (GP0) single click = 50%",
                   measure_pwm(cod, [], [(600000,0),(750000,1)], 1500, 1520, bit=0))
