"""Temporary: reads `sample` reports of the app and prints where the main thread was busy."""
import collections, glob, re, sys
line = re.compile(r"^(?P<lead>[\s+!:|]*)(?P<count>\d+) (?P<name>.+?)  \(in (?P<image>[^)]+)\)")
leaf, inclusive = collections.Counter(), collections.Counter()
for path in sorted(glob.glob(sys.argv[1] + "/*.txt")):
    text = open(path, errors="replace").read()
    start = re.search(r"^\s+(\d+) Thread_\w+.*main-thread.*$", text, re.M)
    if not start: continue
    total, rows = int(start[1]), []
    for raw in text[start.end():].splitlines()[1:]:
        if re.match(r"^\s+\d+ Thread_", raw): break
        found = line.match(raw)
        if found: rows.append((len(found["lead"]), int(found["count"]), found["name"][:150], found["image"]))
    idle = sum(count for _, count, name, _ in rows if name.startswith("mach_msg2_trap"))
    busy = total - idle
    if not total: continue
    print("SAMPLE", path.split("/")[-1], f"busy {100 * busy // total}%")
    if busy * 100 < total * 40: continue
    # The heaviest chain, only frames of the app and the last system frames.
    chain, depth, best = [], -1, None
    index = 0
    while index < len(rows):
        level = rows[index][0]
        same = []
        for at in range(index, len(rows)):
            if rows[at][0] < level: break
            if rows[at][0] == level: same.append(at)
        pick = max(same, key=lambda at: rows[at][1])
        chain.append(rows[pick]); index = pick + 1
        if index >= len(rows) or rows[index][0] <= level: break
    ours = [f"{count} {name}" for _, count, name, image in chain if image.startswith("Spotter")]
    for frame in ours[-7:]: print("   app ", frame)
    for _, count, name, image in chain[-2:]: print("   end ", count, name, image)
    for _, count, name, image in rows:
        if image.startswith("Spotter"): inclusive[name] = inclusive[name] + count
for name, count in inclusive.most_common(40): print("TOTAL", count, name)
