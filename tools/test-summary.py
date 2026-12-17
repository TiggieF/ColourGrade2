"""Say what a Swift test log shows: how many tests ran, what failed and why each skipped one was skipped."""
from collections import defaultdict
import os
from pathlib import Path
import re
import sys

counts = {"passed": 0, "failed": 0, "skipped": 0}
failed, skipped, notes = [], defaultdict(list), {}
for line in Path(sys.argv[1]).read_text(errors="replace").splitlines():
    if found := re.search(r"-\[(\S+ \w+)\] : Test skipped - (.+)", line):
        notes[found[1]] = found[2]
    elif found := re.match(r"Test Case '-\[(\S+ \w+)\]' (passed|failed|skipped)", line):
        name, outcome, reason = found[1], found[2], notes.get(found[1])
    elif found := re.match(r"\S+\s+Test (?!run with )(.+?)(?: with \d+ test cases?)? (passed|failed) after ", line):
        name, outcome, reason = found[1], found[2], None
    elif found := re.match(r"\S+\s+Test (.+?) skipped(?:: \"(.*)\")?\.?$", line):
        name, outcome, reason = found[1], "skipped", found[2]
    else:
        continue
    if "Test skipped - " in line:
        continue
    counts[outcome] += 1
    if outcome == "failed":
        failed.append(name)
    elif outcome == "skipped":
        skipped[reason or "No reason given"].append(name)

report = [f"**{counts['passed']} passed, {counts['failed']} failed, {counts['skipped']} skipped.**", ""]
report += [f"- Failed: `{name}`" for name in failed]
for reason, names in sorted(skipped.items(), key=lambda item: -len(item[1])):
    report.append(f"- Skipped {len(names)}: {reason} ({', '.join(f'`{name}`' for name in names)})")
print("\n".join(report))
if target := os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(target, "a") as summary:
        summary.write("\n".join(report) + "\n")
if not counts["passed"]:
    sys.exit("No test ran.")
