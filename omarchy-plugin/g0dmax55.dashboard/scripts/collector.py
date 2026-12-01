#!/usr/bin/env python3
"""Feeds the conky interpreter in Dashboard.qml: one JSON object per interval.

Supplies the raw values behind the conky variables the ~/conky rc files use
(cpu, freq, top, top_mem, mem, swap, fs_*, diskio, hwmon, nvidia, net, ...).
Reads /proc and /sys directly; shells out only for `ip`, `iwgetid` and
`nvidia-smi` (the latter only while the dGPU is already awake, so polling
never keeps it out of runtime suspend).
"""
import json
import os
import socket
import subprocess
import sys
import time

INTERVAL = float(sys.argv[1]) if len(sys.argv) > 1 else 1.0
CLK_TCK = os.sysconf("SC_CLK_TCK")
PAGE = os.sysconf("SC_PAGE_SIZE")
NCPU = os.cpu_count() or 1


def read(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def read_int(path, default=0):
    try:
        return int(read(path, str(default)))
    except ValueError:
        return default


def run(cmd, timeout=2.0):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def nvidia_pci():
    base = "/sys/bus/pci/devices"
    for d in os.listdir(base):
        if read(f"{base}/{d}/vendor") == "0x10de" and read(f"{base}/{d}/class").startswith("0x03"):
            return f"{base}/{d}"
    return None


NV_PCI = nvidia_pci()
def amd_dev():
    base = "/sys/class/drm"
    for d in sorted(os.listdir(base)):
        if d.startswith("card") and "-" not in d and read(f"{base}/{d}/device/vendor") == "0x1002":
            return f"{base}/{d}/device"
    return "/sys/class/drm/card0/device"


AMD_DEV = amd_dev()


def cpu_times():
    rows = []
    for line in read("/proc/stat").splitlines():
        if line.startswith("cpu"):
            vals = list(map(int, line.split()[1:9]))
            rows.append((sum(vals), vals[3] + vals[4]))
    return rows


def proc_snapshot():
    snap = {}
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/stat") as f:
                raw = f.read()
        except OSError:
            continue
        lpar, rpar = raw.find("("), raw.rfind(")")
        fields = raw[rpar + 2:].split()
        try:
            snap[pid] = (raw[lpar + 1:rpar], fields[0], int(fields[11]) + int(fields[12]), int(fields[21]) * PAGE)
        except (IndexError, ValueError):
            continue
    return snap


def net_dev():
    out = {}
    for line in read("/proc/net/dev").splitlines()[2:]:
        name, data = line.split(":", 1)
        v = data.split()
        out[name.strip()] = (int(v[0]), int(v[8]))
    return out


def disk_io():
    r = w = 0
    for line in read("/proc/diskstats").splitlines():
        p = line.split()
        dev = p[2]
        if (dev.startswith("nvme") and "p" not in dev[5:]) or (dev.startswith("sd") and dev[-1].isalpha()):
            r += int(p[5]) * 512
            w += int(p[9]) * 512
    return r, w


def ipv4_addrs():
    out = {}
    for line in run(["ip", "-4", "-o", "addr", "show"]).splitlines():
        p = line.split()
        if len(p) > 3 and p[2] == "inet":
            out.setdefault(p[1], p[3].split("/")[0])
    return out


def wireless_qual():
    out = {}
    for line in read("/proc/net/wireless").splitlines()[2:]:
        name, rest = line.split(":", 1)
        try:
            out[name.strip()] = min(100, round(float(rest.split()[1].rstrip(".")) / 70 * 100))
        except (ValueError, IndexError):
            pass
    return out


def fs_usage(path):
    try:
        s = os.statvfs(path)
    except OSError:
        return {"used": 0, "size": 0, "perc": 0}
    size = s.f_blocks * s.f_frsize
    used = size - s.f_bfree * s.f_frsize
    return {"used": used, "size": size, "perc": round(used * 100 / size) if size else 0}


def hwmon():
    out = {}
    base = "/sys/class/hwmon"
    for h in os.listdir(base):
        entry = {"name": read(f"{base}/{h}/name")}
        for f in os.listdir(f"{base}/{h}"):
            if f.endswith("_input") and (f.startswith("temp") or f.startswith("fan")):
                v = read_int(f"{base}/{h}/{f}", -1)
                if v >= 0:
                    key = f[:-6]
                    entry[key] = round(v / 1000) if key.startswith("temp") else v
        out[h] = entry
    return out


def nvidia():
    zero = {"gpuutil": 0, "memused": 0, "memmax": 0, "memutil": 0, "temp": 0, "awake": False}
    if not NV_PCI or read(f"{NV_PCI}/power/runtime_status", "active") != "active":
        return zero
    out = run(["nvidia-smi", "--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu",
               "--format=csv,noheader,nounits"], timeout=3.0).strip()
    try:
        u, used, total, t = [int(x.strip()) for x in out.split(",")[:4]]
        return {"gpuutil": u, "memused": used, "memmax": total,
                "memutil": round(used * 100 / total) if total else 0, "temp": t, "awake": True}
    except ValueError:
        return zero


def amd():
    used = read_int(f"{AMD_DEV}/mem_info_vram_used")
    total = read_int(f"{AMD_DEV}/mem_info_vram_total")
    return {"busy": read_int(f"{AMD_DEV}/gpu_busy_percent"), "vramUsed": used // 1048576,
            "vramTotal": total // 1048576, "vramPerc": int(used * 100 / total) if total else 0}


def main():
    prev_cpu, prev_procs = cpu_times(), proc_snapshot()
    prev_net, prev_io, prev_t = net_dev(), disk_io(), time.monotonic()
    tick, essid, nv, addrs = 0, {}, nvidia(), ipv4_addrs()
    time.sleep(INTERVAL)
    while True:
        now = time.monotonic()
        dt = max(0.001, now - prev_t)

        cur_cpu = cpu_times()
        usage = []
        for i, (tot, idle) in enumerate(cur_cpu):
            pt, pi = prev_cpu[i] if i < len(prev_cpu) else (tot, idle)
            dtot = tot - pt
            usage.append(round(100 * (1 - (idle - pi) / dtot)) if dtot > 0 else 0)
        freqs = [read_int(f"/sys/devices/system/cpu/cpu{i}/cpufreq/scaling_cur_freq") // 1000
                 for i in range(NCPU)]

        mem = {}
        for line in read("/proc/meminfo").splitlines():
            k, v = line.split(":", 1)
            mem[k] = int(v.split()[0]) * 1024
        mem_used = mem["MemTotal"] - mem["MemAvailable"]
        swap_used = mem["SwapTotal"] - mem["SwapFree"]

        cur_procs = proc_snapshot()
        running = sum(1 for v in cur_procs.values() if v[1] == "R")
        top_cpu = []
        for pid, (name, _st, ticks, _rss) in cur_procs.items():
            prev = prev_procs.get(pid)
            if prev:
                top_cpu.append((name, (ticks - prev[2]) / CLK_TCK / dt * 100 / NCPU))
        top_cpu.sort(key=lambda r: -r[1])
        top_mem = sorted(((v[0], v[3] * 100 / mem["MemTotal"]) for v in cur_procs.values()), key=lambda r: -r[1])

        if tick % 5 == 0:
            addrs = ipv4_addrs()
        qual = wireless_qual()
        cur_net = net_dev()
        net = {}
        for name, (rxb, txb) in cur_net.items():
            if name == "lo":
                continue
            p = prev_net.get(name, (rxb, txb))
            flags = int(read(f"/sys/class/net/{name}/flags", "0x0"), 16)
            if name in qual and (tick % 10 == 0 or name not in essid):
                essid[name] = run(["iwgetid", name, "-r"]).strip()
            net[name] = {"up": bool(flags & 1), "addr": addrs.get(name, "No Address"),
                         "rx": max(0, (rxb - p[0]) / dt), "tx": max(0, (txb - p[1]) / dt),
                         "rxTotal": rxb, "txTotal": txb, "essid": essid.get(name, ""), "qual": qual.get(name, 0)}

        cur_io = disk_io()
        if tick % 2 == 0:
            nv = nvidia()

        data = {
            "host": socket.gethostname(), "machine": os.uname().machine,
            "uptime": float(read("/proc/uptime", "0").split()[0]),
            "load": " ".join(read("/proc/loadavg").split()[:3]),
            "cpu": {"usage": usage, "freq": freqs},
            "procs": {"total": len(cur_procs), "running": running,
                      "topCpu": [{"name": n, "pct": v} for n, v in top_cpu[:10]],
                      "topMem": [{"name": n, "pct": v} for n, v in top_mem[:10]]},
            "mem": {"used": mem_used, "total": mem["MemTotal"], "perc": round(mem_used * 100 / mem["MemTotal"])},
            "swap": {"used": swap_used, "total": mem["SwapTotal"],
                     "perc": round(swap_used * 100 / mem["SwapTotal"]) if mem["SwapTotal"] else 0},
            "fs": {"/": fs_usage("/"), "/boot": fs_usage("/boot")},
            "io": {"read": max(0, (cur_io[0] - prev_io[0]) / dt), "write": max(0, (cur_io[1] - prev_io[1]) / dt)},
            "hwmon": hwmon(), "net": net, "nvidia": nv, "amd": amd(),
        }
        try:
            sys.stdout.write(json.dumps(data, separators=(",", ":")) + "\n")
            sys.stdout.flush()
        except BrokenPipeError:
            return

        prev_cpu, prev_procs, prev_net, prev_io, prev_t = cur_cpu, cur_procs, cur_net, cur_io, now
        tick += 1
        time.sleep(INTERVAL)


if __name__ == "__main__":
    main()
