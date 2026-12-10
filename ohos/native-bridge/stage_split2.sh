#!/usr/bin/env bash
set -e
W=/mnt/d/Users/liqih/Documents/deepseek-harness/default-workspace
LIB=$W/MHGU-Relink/ohos/mhgu-hap/entry/libs/arm64-v8a
cp -L /root/build/mhgu-ohos/libmhgu.so $LIB/libmhgu.so
cp -L /root/build/mhgu-ohos/libmhgucore.so $LIB/libmhgucore.so
cp -L /root/build/mhgu-ohos/libmhgugame.so $LIB/libmhgugame.so
rm -f $LIB/libSDL3.so.0 $LIB/libSDL3.so
ls -la $LIB/