#!/usr/bin/env python3
"""cancho-os's numbers of N8 in QEMU, for two images at once (docs/native-gap.md; run by scripts/measure-gap.sh).

    python3 scripts/measure_gap_os.py --image llvm=DIR --image native=DIR --key KEY --disk FAT.img [--rounds 3] [--port 15522]

Each DIR holds what cancho-os's `build.sh` made with that backend: `kernel8.img`, `kernel-virt.elf` and `servos` (the simulated
servo bus, built for this machine). KEY is the private key whose `.pub` the images were built with (`AUTHORIZED=`). FAT.img is a
FAT32 volume of a power-of-two size holding `BIG2M.BIN` (2 MiB). In each round every image is booted in turn, the order reversed
every other round, and on each boot:

  * `virt` (QEMU's own board, the card a virtio disk read-only): `net up`, `net ssh on`, then three logins of OpenSSH's client,
    each `ssh -p PORT cancho@127.0.0.1 about`, timed from the client's start to its exit (the first one apart: the host's key is
    made then); then `sum BIG2M.BIN` typed at the console, timed from the line's end to the prompt's return.
  * `raspi3b` (the Pi 3, the volume as its SD card, a copy for each boot, the simulated servos on the second serial port):
    `disk`, `sum BIG2M.BIN` on the card, and `arm pose` (the servos read and the arm's kinematics, floating point), each timed the
    same way.

Every answer is checked (the hash is the one hashlib gives, `about` names cancho-os, `arm pose` printed a pose): a wrong answer
is an error, not a time. Prints a line per measurement (`os BACKEND MEASURE ROUND SECONDS`) and then, per measure and
backend, the median with the least and the most. The times are the host's clock around an emulated machine: they say how two
images compare under the same emulator, not what a board takes.
"""
import argparse
import hashlib
import os
import shutil
import statistics
import subprocess
import sys
import tempfile
import threading
import time


class Machine:
    """One qemu-system-aarch64, its console on a pipe, what it printed kept with when."""

    def __init__(self, args, cwd):
        self.p = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, cwd=cwd)
        self.out = bytearray()
        self.lock = threading.Lock()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        while True:
            b = self.p.stdout.read1(65536)
            if not b:
                return
            with self.lock:
                self.out += b

    def mark(self):
        with self.lock:
            return len(self.out)

    def since(self, at):
        with self.lock:
            return bytes(self.out[at:])

    def prompt(self, at, timeout):
        """Wait until the console, after `at`, ends with the shell's prompt; the time it came back."""
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            if self.since(at).endswith(b"\n> "):
                return time.monotonic()
            if self.p.poll() is not None:
                break
            time.sleep(0.005)
        raise RuntimeError("no prompt within %d s; the console said:\n%s" % (timeout, self.since(at)[-2000:].decode("latin-1")))

    def type(self, line, timeout=600):
        """Type a line; (seconds from its end to the prompt's return, what was printed)."""
        at = self.mark()
        self.p.stdin.write(line.encode() + b"\r")
        self.p.stdin.flush()
        start = time.monotonic()
        back = self.prompt(at, timeout)
        return back - start, self.since(at).decode("latin-1")

    def stop(self):
        self.p.kill()
        self.p.wait()


def check(cond, what, text):
    if not cond:
        raise RuntimeError("%s; the answer was:\n%s" % (what, text[-2000:]))


def virt(d, key, disk, port, want):
    qemu = ["qemu-system-aarch64", "-M", "virt", "-cpu", "cortex-a57", "-m", "1G", "-global", "virtio-mmio.force-legacy=false",
            "-netdev", "user,id=n0,net=10.0.0.0/24,host=10.0.0.1,hostfwd=tcp:127.0.0.1:%d-10.0.0.2:22" % port,
            "-device", "virtio-net-device,netdev=n0", "-device", "virtio-rng-device",
            "-drive", "file=%s,format=raw,if=none,id=d0,readonly=on" % disk, "-device", "virtio-blk-device,drive=d0",
            "-kernel", os.path.join(d, "kernel-virt.elf"), "-serial", "stdio", "-display", "none", "-monitor", "none"]
    m = Machine(qemu, d)
    try:
        m.prompt(0, 120)
        m.type("net up")
        m.type("net ssh on")
        ssh = ["ssh", "-p", str(port), "-i", key, "-o", "IdentitiesOnly=yes", "-o", "StrictHostKeyChecking=no", "-o",
               "UserKnownHostsFile=/dev/null", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=60", "cancho@127.0.0.1", "about"]
        times = []
        for _ in range(3):
            start = time.monotonic()
            r = subprocess.run(ssh, stdin=subprocess.DEVNULL, capture_output=True, timeout=600)
            times.append(time.monotonic() - start)
            text = (r.stdout + r.stderr).decode("latin-1")
            check(r.returncode == 0 and "cancho-os" in text, "ssh ... about did not answer", text)
        secs, text = m.type("sum BIG2M.BIN")
        check(want in text, "sum BIG2M.BIN on the virtio disk is not " + want, text)
        return {"ssh login, the first": times[0], "ssh login, again (median of 2)": statistics.median(times[1:]),
                "sum of 2 MiB, virtio disk": secs}
    finally:
        m.stop()


def pi3(d, disk, work, want):
    card = os.path.join(work, "sd.img")
    shutil.copyfile(disk, card)
    bus = os.path.join(work, "bus")
    for end in (".in", ".out"):
        if os.path.exists(bus + end):
            os.unlink(bus + end)
        os.mkfifo(bus + end)
    # the servos read what the board writes (bus.out) and answer into bus.in, as cancho-os's test.sh does
    sim = subprocess.Popen("exec %s < %s.out > %s.in" % (os.path.join(d, "servos"), bus, bus), shell=True)
    qemu = ["qemu-system-aarch64", "-M", "raspi3b", "-kernel", os.path.join(d, "kernel8.img"), "-serial", "stdio",
            "-serial", "pipe:" + bus, "-drive", "file=%s,format=raw,if=sd" % card, "-display", "none", "-monitor", "none"]
    m = Machine(qemu, d)
    try:
        m.prompt(0, 120)
        m.type("disk")
        secs, text = m.type("sum BIG2M.BIN")
        check(want in text, "sum BIG2M.BIN on the SD card is not " + want, text)
        pose, ptext = m.type("arm pose")
        if os.environ.get("MEASURE_GAP_SHOW"):
            print(text + ptext, file=sys.stderr)
        check("gripper at" in ptext, "arm pose printed no pose", ptext)
        return {"sum of 2 MiB, SD card (Pi 3)": secs, "arm pose (Pi 3, simulated servos)": pose}
    finally:
        m.stop()
        sim.kill()
        sim.wait()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", action="append", required=True, help="NAME=DIR")
    ap.add_argument("--key", required=True)
    ap.add_argument("--disk", required=True)
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--port", type=int, default=15522)
    a = ap.parse_args()
    images = [tuple(i.split("=", 1)) for i in a.image]
    want = hashlib.sha256(subprocess.run(["mtype", "-i", a.disk, "::BIG2M.BIN"], capture_output=True, check=True).stdout).hexdigest()
    rows = {}
    work = tempfile.mkdtemp(prefix="measure-gap-os.")
    try:
        for r in range(a.rounds):
            order = images if r % 2 == 0 else list(reversed(images))
            for name, d in order:
                d = os.path.abspath(d)
                got = virt(d, os.path.abspath(a.key), os.path.abspath(a.disk), a.port, want)
                got.update(pi3(d, os.path.abspath(a.disk), work, want))
                for what, secs in got.items():
                    print("os %s %s round %d: %.3f s" % (name, what, r + 1, secs), flush=True)
                    rows.setdefault(what, {}).setdefault(name, []).append(secs)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print("summary (seconds: median (least, most) of %d rounds)" % a.rounds)
    for what, by in rows.items():
        cells = ["%s %.3f (%.3f, %.3f)" % (n, statistics.median(v), min(v), max(v)) for n, v in by.items()]
        print("  %s: %s" % (what, "; ".join(cells)))


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, subprocess.SubprocessError, OSError) as e:
        print("measure_gap_os: %s" % e, file=sys.stderr)
        sys.exit(1)
