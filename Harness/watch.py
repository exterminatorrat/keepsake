"""Takes a sample of the app on this Mac, where the simulator runs it."""
import os, subprocess, sys, time

device, out = sys.argv[1], sys.argv[2]
always = len(sys.argv) > 3

def pids():
    text = subprocess.run(["pgrep", "-f", "KeepsakeTracking.app/KeepsakeTracking"], capture_output=True, text=True).stdout
    return {int(line) for line in text.split()}

def sample(pid, seconds, name):
    done = subprocess.run(["sudo", "-n", "sample", str(pid), str(seconds), "1", "-mayDie", "-file", f"{out}.{name}.txt"], capture_output=True, text=True)
    print(time.time(), name, pid, done.returncode, done.stderr[-300:], flush=True)

old = pids()
print("old", old, flush=True)
pid = None
for _ in range(600):
    fresh = pids() - old
    if fresh: pid = max(fresh); break
    time.sleep(0.5)
if pid is None: sys.exit("never started")
print(time.time(), "started", pid, flush=True)
if always:
    wait, long = ([int(n) for n in sys.argv[3:5]] + [16])[:2] if len(sys.argv) > 4 else (11, 16)
    time.sleep(wait)
    sample(pid, long, "sample")
    sys.exit()
time.sleep(8)
data = subprocess.run(["xcrun", "simctl", "get_app_container", device, "org.keepsake.local-tracking", "data"], capture_output=True, text=True).stdout.strip()
probe = os.path.join(data, "Documents/probe.csv")
while True:
    time.sleep(1)
    try: os.kill(pid, 0)
    except OSError:
        print(time.time(), "gone", flush=True)
        break
    if time.time() - os.path.getmtime(probe) > 4:
        sample(pid, 3, "hang")
        break
