// SPDX-License-Identifier: MIT
// Copyright (c) 2026 MHGU-Relink contributors
// Ported byte-for-byte from android/java/io/github/mhsave/SaveConverter.java.

export const SIZE_MHGU: number = 5159100;
export const SIZE_MHXX: number = 4726152;

const MARK_OFFSET: number = 0x14;
const MARK: number[] = [0x74, 0xee, 0xb2, 0x36];

const GU_HEADER: number = 1625244;
const XX_HEADER: number = 1205364;
const GU_SLOTS: number[] = [1625244, 2803037, 3980833];
const GU_CHATS: number[] = [2792741, 3970537, 5148333];
const XX_SLOTS: number[] = [1205364, 2378801, 3552241];
const XX_CHATS: number[] = [2372861, 3546301, 4719741];

const CHAT_COUNT: number = 99;
const XX_CHAT_STEP: number = 60;
const GU_CHAT_STEP: number = 104;
const GU_CHAT_PAD: number = GU_CHAT_STEP - XX_CHAT_STEP;
const TAIL: number = 471;

function requireSize(data: Uint8Array, size: number, what: string): void {
  const actual: number = data == null ? 0 : data.byteLength;
  if (actual !== size) {
    throw new Error('存档大小不正确（bytes）：' + what + ' 需要 ' + size + ' 字节，实际是 ' + actual + ' 字节。');
  }
}

function requireMhgu(data: Uint8Array): void {
  requireSize(data, SIZE_MHGU, 'MHGU 存档');
  for (let i: number = 0; i < MARK.length; i++) {
    if (data[MARK_OFFSET + i] !== MARK[i]) {
      throw new Error('存档标记不正确（marker）：偏移 0x14 处不是 74 ee b2 36，这不是 MHGU 存档。');
    }
  }
}

function requireMhxx(data: Uint8Array): void {
  requireSize(data, SIZE_MHXX, 'MHXX 存档');
}

export function isMhgu(data: Uint8Array): boolean {
  if (data == null || data.byteLength !== SIZE_MHGU) {
    return false;
  }
  for (let i: number = 0; i < MARK.length; i++) {
    if (data[MARK_OFFSET + i] !== MARK[i]) {
      return false;
    }
  }
  return true;
}

export function isMhxx(data: Uint8Array): boolean {
  return data != null && data.byteLength === SIZE_MHXX;
}

export function toSwitch(xx: Uint8Array, guTemplate: Uint8Array): Uint8Array {
  requireMhxx(xx);
  requireMhgu(guTemplate);

  const out: Uint8Array = new Uint8Array(SIZE_MHGU);
  out.set(guTemplate.subarray(0, 40), 0);
  out.set(xx.subarray(4, 8), 40);
  out.set(guTemplate.subarray(44, GU_HEADER), 44);

  let at: number = GU_HEADER;
  for (let i: number = 0; i < 3; i++) {
    const slotLength: number = GU_CHATS[i] - GU_SLOTS[i];
    out.set(xx.subarray(XX_SLOTS[i], XX_SLOTS[i] + slotLength), at);
    at += slotLength;
    for (let j: number = 0; j < CHAT_COUNT; j++) {
      out.set(xx.subarray(XX_CHATS[i] + j * XX_CHAT_STEP,
        XX_CHATS[i] + j * XX_CHAT_STEP + XX_CHAT_STEP), at);
      at += XX_CHAT_STEP;
      at += GU_CHAT_PAD;
    }
  }
  out.set(xx.subarray(XX_CHATS[2] + CHAT_COUNT * XX_CHAT_STEP,
    XX_CHATS[2] + CHAT_COUNT * XX_CHAT_STEP + TAIL), at);
  at += TAIL;

  if (at !== SIZE_MHGU) {
    throw new Error('内部错误：MHXX 转换长度是 ' + at + '，应为 ' + SIZE_MHGU);
  }
  return out;
}

export function to3ds(gu: Uint8Array, xxTemplate: Uint8Array): Uint8Array {
  requireMhgu(gu);
  requireMhxx(xxTemplate);

  const out: Uint8Array = new Uint8Array(SIZE_MHXX);
  out.set(xxTemplate.subarray(0, 4), 0);
  out.set(gu.subarray(40, 44), 4);
  out.set(xxTemplate.subarray(8, XX_HEADER), 8);

  let at: number = XX_HEADER;
  for (let i: number = 0; i < 3; i++) {
    const slotLength: number = XX_CHATS[i] - XX_SLOTS[i];
    out.set(gu.subarray(GU_SLOTS[i], GU_SLOTS[i] + slotLength), at);
    at += slotLength;
    for (let j: number = 0; j < CHAT_COUNT; j++) {
      out.set(gu.subarray(GU_CHATS[i] + j * GU_CHAT_STEP,
        GU_CHATS[i] + j * GU_CHAT_STEP + XX_CHAT_STEP), at);
      at += XX_CHAT_STEP;
    }
  }
  out.set(gu.subarray(GU_CHATS[2] + CHAT_COUNT * GU_CHAT_STEP,
    GU_CHATS[2] + CHAT_COUNT * GU_CHAT_STEP + TAIL), at);
  at += TAIL;

  if (at !== SIZE_MHXX) {
    throw new Error('内部错误：MHGU 转换长度是 ' + at + '，应为 ' + SIZE_MHXX);
  }
  return out;
}

export function selfTest(): string {
  try {
    const guTemplate: Uint8Array = new Uint8Array(SIZE_MHGU);
    for (let i: number = 0; i < guTemplate.length; i++) {
      guTemplate[i] = (i * 31 + 7) & 0xff;
    }
    for (let i: number = 0; i < MARK.length; i++) {
      guTemplate[MARK_OFFSET + i] = MARK[i];
    }
    for (let i: number = 0; i < 3; i++) {
      for (let j: number = 0; j < CHAT_COUNT; j++) {
        for (let k: number = XX_CHAT_STEP; k < GU_CHAT_STEP; k++) {
          guTemplate[GU_CHATS[i] + j * GU_CHAT_STEP + k] = 0;
        }
      }
    }

    const xxTemplate: Uint8Array = new Uint8Array(SIZE_MHXX);
    for (let i: number = 0; i < xxTemplate.length; i++) {
      xxTemplate[i] = (i * 17 + 3) & 0xff;
    }
    xxTemplate[0] = 0x58;
    xxTemplate[1] = 0x58;
    xxTemplate[2] = 0x54;
    xxTemplate[3] = 0x31;

    const gu: Uint8Array = guTemplate.slice();
    if (!isMhgu(gu) || !isMhxx(xxTemplate)) {
      return 'FAIL: 合成存档校验失败';
    }

    const xx: Uint8Array = to3ds(gu, xxTemplate);
    const guBack: Uint8Array = toSwitch(xx, guTemplate);
    if (guBack.byteLength !== SIZE_MHGU) {
      return 'FAIL: 回环长度 ' + guBack.byteLength + '，应为 ' + SIZE_MHGU;
    }
    for (let i: number = 0; i < SIZE_MHGU; i++) {
      if (guBack[i] !== gu[i]) {
        return 'FAIL: 回环字节不一致 @ ' + i + '：' + gu[i] + ' != ' + guBack[i];
      }
    }
    return 'OK';
  } catch (error) {
    if (error instanceof Error) {
      return 'FAIL: ' + error.message;
    }
    return 'FAIL: 未知异常';
  }
}
