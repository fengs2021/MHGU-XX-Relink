#!/usr/bin/env bash
set +e
bash /root/build/mhgu-ohos/sdl_clean.sh > /mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace/build/mhgu/ohos-audio-build.log 2>&1
echo "sdl rc=$?"
bash /root/build/mhgu-ohos/rebuild_setsurface2.sh 2>&1 | tail -2
bash /root/build/mhgu-ohos/relink_core_sync.sh 2>&1 | tail -2
bash /root/build/mhgu-ohos/stage_split2.sh 2>&1 | tail -2
cd /mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
bash /root/build/mhgu-ohos/build_hap.sh 2>&1 | tail -3
NODE=/root/node-host/bin/node; [ -x "$NODE" ] || NODE=node
"$NODE" tools/hokit-asar/cdp.mjs tools/hokit-asar/resign-expr-mhgurelink.js > /tmp/sign-v104.log 2>&1
grep -E '"success"' /tmp/sign-v104.log | head -1
SRC="/mnt/c/Users/liqih/AppData/Local/ho-kit/sign/output/MHGU-Recomp-OHOS-unsigned_signed.hap"
OUT=build/mhgu/ohos-port/MHGU-Recomp-OHOS-v104-signed.hap
cp -f "$SRC" "$OUT"
ls -la "$OUT"
md5sum "$OUT"
echo '=== device ==='
tools/hdc-oh/hdc.exe tconn 192.168.2.247:45957 2>&1 | head -1
tools/hdc-oh/hdc.exe list targets 2>&1 | head -2
echo '=== publish ==='
bash scripts/cf-share.sh "$OUT" --name mhgu-ohos-v104.hap >/dev/null 2>&1 &
sleep 10
curl -sI --max-time 25 https://dl.fengs.fun/mhgu-ohos-v104.hap 2>&1 | grep -iE 'HTTP|content-length'