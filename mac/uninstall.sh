#!/bin/bash
# ลบโปรแกรม โดยเก็บคลิปและข้อมูลไว้ ใส่ --all เพื่อลบข้อมูลด้วย
D="$HOME/Library/Application Support/PaiClip"
curl -s -m 2 -X POST -H "x-paiclip: 1" http://localhost:8787/api/quit >/dev/null 2>&1; sleep 2
rm -rf "$HOME/Applications/PaiClip.app" "$D/program" "$D/venv" "$D/python" "$D/bin"
[ "${1:-}" = "--all" ] && rm -rf "$D"
echo "ลบแล้ว"
