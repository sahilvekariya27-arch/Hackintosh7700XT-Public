#!/bin/bash
# Materialize user-initiated desktop commands. Run on the prepared, private test kit only.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/../.." && pwd -P)
cd "$1"
test -d Candidate && test -d Original && test -d Probe
cp "$root"/scripts/smoothness/{kit.py,rehearse.py,switch.py,Recovery.md} "$root"/tests/smoothness/{compare.py,display.py} .
for task in Install Backup Benchmark Rollback Diagnostics;do
    printf '%s\n' '#!/bin/bash' 'set -euo pipefail' 'cd "$(dirname "$0")"' "exec /usr/bin/python3 -I kit.py $task" > "$task.command"
    chmod 700 "$task.command"
    bash -n "$task.command"
done
/usr/bin/python3 -I - <<'PY'
import hashlib
from pathlib import Path
root=Path('.')
with Path('Package.sha256').open('w') as f:
    for p in sorted(root.rglob('*')):
        if p.is_symlink():raise SystemExit('Refusing symlink '+str(p))
        if p.is_file() and p.name not in ['Package.sha256','.DS_Store'] and not p.parts[0].startswith(('Before-','Benchmark-')):
            f.write(hashlib.sha256(p.read_bytes()).hexdigest()+'  ./'+str(p)+'\n')
PY
shasum -a 256 -c Package.sha256 >/dev/null
