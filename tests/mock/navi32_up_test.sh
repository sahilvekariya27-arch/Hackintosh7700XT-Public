#!/bin/bash
# SPDX-License-Identifier: MIT
# Exercise the real boot scripts with an empty fake firmware set and no hardware.
set -eu
src=$(cd "$(dirname "$0")/../../tools/phxctl" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" FW="$tmp/fw" PHXCTL="$tmp/bin/phxctl" PATH="$tmp/bin:$PATH"
mkdir -p "$FW" "$HOME/gpu/phxctl" "$tmp/bin"
awk '!/^#/ {print $1}' "$src/../firmware/fw.navi32.lock" | while read -r file; do touch "$FW/$file"; done
touch "$FW/zero-1m.bin"
# Replace every absolute executable before running. No sudo or shutdown is needed.
sed -e 's|/sbin/shutdown|false|g' -e 's|SUDO=sudo|SUDO=|g' "$src/bringup_navi32.sh" >"$HOME/gpu/phxctl/bringup_navi32.sh"
sed 's|sudo -n /usr/local/sbin/mesboot|fake_mesboot|g' "$src/navi32_up.sh" >"$tmp/up.sh"
cat >"$PHXCTL" <<'EOF'
#!/bin/bash
case "$1" in
  regs)
    if [ "$2" = 0xeef5 ]; then echo "0x0eef5: $SDMA"; exit 0; fi
    echo "0x16091: 0x00000001"
    [ "$2" != 0x21a0 ] || printf '0x021a0: 0x00000000\n0x0ee82: 0xc000001f\n' ;;
  loadfw|raw|autoload)
    status=0
    [ "$FAIL" != "$1" ] || status=1
    echo "$1 -> kr 0x00000000  status 0x0000000$status  10 us" ;;
  smu) echo "smu -> kr 0x00000000 resp 0x01 (OK)" ;;
  wreg) echo "wreg -> kr 0x00000000  readback 0x00000000" ;;
  psp|stage) : ;;
  *) exit 1 ;;
esac
EOF
cat >"$tmp/bin/fake_mesboot" <<'EOF'
#!/bin/bash
case "$1" in
  gart|mes) [ "$FAIL" != "$1" ] ;;
  kiqres) echo 'scratch0=0xdeadbeef' ;;
  schedkiq) echo 'QUERY_SCHED_STATUS OK' ;;
  cs) echo 'testbuf=0xfeedf00d'
      if [ "$FAIL" = cs ]; then echo 'adopt queue -> kr 0x1'; else echo 'adopt queue -> kr 0x0'; fi ;;
  gfxq) [ "$FAIL" = gfxring ] || echo 'testbuf=0x6f7a6f7a'
        if [ "$FAIL" = gfxq ]; then echo 'adopt gfx queue -> kr 0x1'; else echo 'adopt gfx queue -> kr 0x0'; fi ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/"*
FAIL=none bash "$tmp/up.sh" > "$tmp/log" || { cat "$tmp/log"; exit 1; }
grep -qx 'navi32 up: compute + gfx queues ready' "$tmp/log"
for step in raw loadfw autoload gart mes cs gfxring gfxq; do
  if FAIL="$step" bash "$tmp/up.sh" >"$tmp/log" || grep -q 'queues ready' "$tmp/log"; then
    echo "false success for $step"; exit 1
  fi
done
SDMA=0x00000003 sh "$src/sdma_idle.sh" --status
if SDMA=0x00000300 sh "$src/sdma_idle.sh" --status; then exit 1; fi
echo 'PASS  Navi 32 bring-up, eight failure paths and read-only SDMA checks'
