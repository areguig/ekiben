# Usage: python3 -I busy.py <sample output>: main-thread busy samples (1 ms each) = all minus run-loop waits.
import re, sys
lines = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(lines) if "Main Thread" in l and "Thread_" in l)
total = int(re.search(r"(\d+) Thread_", lines[start]).group(1))
end = next((i for i in range(start + 1, len(lines)) if re.match(r"\s{4}\d+ Thread_", lines[i])), len(lines))
idle = 0
for l in lines[start:end]:
    m = re.search(r"[+!:| ]+(\d+) __CFRunLoopServiceMachPort", l)
    if m: idle += int(m.group(1))
print(f"main thread busy {total - idle} ms of {total} sampled")
