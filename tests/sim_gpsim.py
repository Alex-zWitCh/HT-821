import os, pty, tty, select, subprocess, time, re, sys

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

def run_until(g, target, max_runs=200):
    """Run until the cycle counter is >= target.  Stops caused by stimulus
    callbacks, cycle breakpoints below target, or SLEEP breakpoints are simply
    resumed, which is required for the wake-reset variant."""
    for _ in range(max_runs):
        g.cmd("run")
        if g.cycle() >= target:
            return
    raise RuntimeError("could not reach cycle %d" % target)

def make_stim(events, name):
    if not events:
        events = [(1, 1)]
    ev = ",".join("%d,%d" % (c, v) for c, v in events)
    return ("stimulus asynchronous_stimulus initial_state 1 start_cycle 0 "
            "period 100000000 {%s} name %s end" % (ev, name))

def run_scenario(cod, b1_events, b2_events, samples_ms, btn2_bit=2, red_bit=1,
                 extra_breaks=(), gp4_events=None):
    g = G()
    try:
        g.cmd("load " + cod)
        g.cmd("node n3"); g.cmd("node n2")
        g.cmd(make_stim(b1_events, "s3"))
        g.cmd(make_stim(b2_events, "s2"))
        g.cmd("attach n3 gpio3 s3")
        g.cmd("attach n2 gpio%d s2" % btn2_bit)
        if gp4_events is not None:
            g.cmd("node n4")
            g.cmd(make_stim(gp4_events, "s4"))
            g.cmd("attach n4 gpio4 s4")
        for b in extra_breaks:
            g.cmd("break e %s" % b)
        for ms in samples_ms:
            g.cmd("break c %d" % (ms*1000))
        rows = []
        for ms in samples_ms:
            run_until(g, ms*1000)
            d1 = g.reg(0x07); d2 = g.reg(0x08); md = g.reg(0x0D); gp = g.reg(0x06)
            rows.append(dict(t=ms, d1=d1, d2=d2, mode=md,
                             red=(gp>>red_bit)&1, gp1=(gp>>1)&1,
                             gp2=(gp>>2)&1, gp0=gp&1, gp5=(gp>>5)&1))
        return rows
    finally:
        g.close()

def show(name, rows):
    print("=== %s ===" % name)
    prev = None
    for r in rows:
        cur = (r["d1"], r["d2"], r["mode"], r["red"])
        if cur != prev:
            print("  t=%4dms d1=0x%02X d2=0x%02X mode=%d red=%d" %
                  (r["t"], r["d1"], r["d2"], r["mode"], r["red"]))
            prev = cur

def measure_pwm(cod, b1_events, b2_events, start_ms, end_ms, bit=5, btn2_bit=2):
    g = G()
    try:
        g.cmd("load " + cod)
        g.cmd("node n3"); g.cmd("node n2")
        g.cmd(make_stim(b1_events, "s3"))
        g.cmd(make_stim(b2_events, "s2"))
        g.cmd("attach n3 gpio3 s3")
        g.cmd("attach n2 gpio%d s2" % btn2_bit)
        g.cmd("break c %d" % (start_ms*1000))
        run_until(g, start_ms*1000)
        g.cmd("break ch gpio")
        g.cmd("break c %d" % (end_ms*1000))
        tr = []
        for _ in range(4000):
            g.cmd("run")
            cyc = g.cycle()
            lvl = (g.reg(0x06) >> bit) & 1
            tr.append((cyc, lvl))
            if cyc >= end_ms*1000:
                break
        return tr
    finally:
        g.close()

def pwm_stats(tr):
    ev = tr[:-1]
    highs=[]; hs=[c for c,l in ev if l==1]
    for i in range(1,len(ev)):
        if ev[i][1]==0 and ev[i-1][1]==1:
            highs.append(ev[i][0]-ev[i-1][0])
    per=[hs[i]-hs[i-1] for i in range(1,len(hs))]
    return highs, per

def report_pwm(name, tr):
    hi, per = pwm_stats(tr)
    print("=== %s ===" % name)
    print("  transitions:", len(tr)-1, "final pin level:", tr[-1][1])
    if hi:
        print("  high ticks: min=%d max=%d avg=%.1f" % (min(hi),max(hi),sum(hi)/len(hi)))
    if per:
        print("  period: avg=%.1f -> %.1f Hz" % (sum(per)/len(per), 1000000.0/(sum(per)/len(per))))


if __name__ == "__main__":
    cod = sys.argv[1] if len(sys.argv) > 1 else "build/base.cod"
    which = sys.argv[2] if len(sys.argv) > 2 else "all"

    if which in ("all","A"):
        rows = run_scenario(cod,
            [(600000,0),(750000,1),(1600000,0),(1750000,1)], [], [400,1200,2000,2400])
        show("A single click on/off LED1", rows)
    if which in ("all","B"):
        rows = run_scenario(cod,
            [(600000,0),(750000,1),(900000,0),(1050000,1)], [], [500,1300])
        show("B double click LED1 -> 100%", rows)
    if which in ("all","C"):
        rows = run_scenario(cod,
            [(600000,0),(750000,1),(1500000,0),(6200000,1)], [],
            list(range(500,6700,50)))
        show("C hold on LED1 -> 2..100% stepping", rows)
    if which in ("all","D"):
        rows = run_scenario(cod,
            [(600000,0),(1300000,1),(3000000,0),(3150000,1)],
            [(1800000,0),(2500000,1)], [500,1200,2000,2600,3200])
        show("D GP1: hold-enter, hold-ignored, click-exit", rows)
    if which in ("all","P"):
        report_pwm("P off", measure_pwm(cod, [], [], 500, 600))
        report_pwm("P 50%", measure_pwm(cod, [(600000,0),(750000,1)], [], 1500, 1520))
        report_pwm("P 100%", measure_pwm(cod, [(600000,0),(750000,1),(900000,0),(1050000,1)], [], 1500, 1600))
