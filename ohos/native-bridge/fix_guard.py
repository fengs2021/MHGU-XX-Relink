#!/usr/bin/env python3
p='/root/build/relink/runtime/nvn/vulkan/device.c'
s=open(p).read()
old='#ifdef __ANDROID__' + chr(10) + 'static void *surface_window;'
new='#if defined(__ANDROID__) || defined(__OHOS__)' + chr(10) + 'static void *surface_window;'
assert old in s, 'pattern not found'
s=s.replace(old,new,1)
open(p,'w').write(s)
print('lifecycle guard done')