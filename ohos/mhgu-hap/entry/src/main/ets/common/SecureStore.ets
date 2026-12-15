import huks from '@ohos.security.huks';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';

const KEY_ALIAS: string = 'relink.cloud.dav';
const AE_TAG_BYTES: number = 16;
const B64: util.Base64Helper = new util.Base64Helper();
const ENCODER: util.TextEncoder = new util.TextEncoder();
const DECODER: util.TextDecoder = new util.TextDecoder();

function param(tag: huks.HuksTag, value: number | Uint8Array): huks.HuksParam {
  const p: huks.HuksParam = { tag: tag, value: value };
  return p;
}

async function ensureKey(): Promise<void> {
  if (await huks.isKeyItemExist(KEY_ALIAS, {})) {
    return;
  }
  await huks.generateKeyItem(KEY_ALIAS, {
    properties: [
      param(huks.HuksTag.HUKS_TAG_ALGORITHM, huks.HuksKeyAlg.HUKS_ALG_AES),
      param(huks.HuksTag.HUKS_TAG_KEY_SIZE, huks.HuksKeySize.HUKS_AES_KEY_SIZE_256),
      param(huks.HuksTag.HUKS_TAG_PURPOSE,
        huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT),
      param(huks.HuksTag.HUKS_TAG_BLOCK_MODE, huks.HuksCipherMode.HUKS_MODE_GCM),
      param(huks.HuksTag.HUKS_TAG_PADDING, huks.HuksKeyPadding.HUKS_PADDING_NONE),
      param(huks.HuksTag.HUKS_TAG_KEY_STORAGE_FLAG, huks.HuksKeyStorageType.HUKS_STORAGE_PERSISTENT),
      param(huks.HuksTag.HUKS_TAG_AE_TAG_LEN, AE_TAG_BYTES)
    ]
  });
}

function cipherOptions(iv: Uint8Array, data?: Uint8Array): huks.HuksOptions {
  const properties: huks.HuksParam[] = [
    param(huks.HuksTag.HUKS_TAG_ALGORITHM, huks.HuksKeyAlg.HUKS_ALG_AES),
    param(huks.HuksTag.HUKS_TAG_KEY_SIZE, huks.HuksKeySize.HUKS_AES_KEY_SIZE_256),
    param(huks.HuksTag.HUKS_TAG_PURPOSE,
      huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT),
    param(huks.HuksTag.HUKS_TAG_BLOCK_MODE, huks.HuksCipherMode.HUKS_MODE_GCM),
    param(huks.HuksTag.HUKS_TAG_PADDING, huks.HuksKeyPadding.HUKS_PADDING_NONE),
    param(huks.HuksTag.HUKS_TAG_IV, iv),
    param(huks.HuksTag.HUKS_TAG_AE_TAG_LEN, AE_TAG_BYTES)
  ];
  const options: huks.HuksOptions = { properties };
  if (data !== undefined) {
    options.inData = data;
  }
  return options;
}

function aeTagOf(result: huks.HuksReturnResult): Uint8Array | undefined {
  if (result.properties === undefined) {
    return undefined;
  }
  for (const item of result.properties) {
    if (item.tag === huks.HuksTag.HUKS_TAG_AE_TAG && item.value instanceof Uint8Array) {
      return item.value as Uint8Array;
    }
  }
  return undefined;
}

export async function encryptSecret(plain: string): Promise<string> {
  if (plain.length === 0) {
    return '';
  }
  await ensureKey();
  const iv: Uint8Array = cryptoFramework.createRandom().generateRandomSync(12).data;
  const session = await huks.initSession(KEY_ALIAS, cipherOptions(iv));
  await huks.updateSession(session.handle, cipherOptions(iv));
  const result = await huks.finishSession(session.handle, cipherOptions(iv, ENCODER.encodeInto(plain)));
  const tag = aeTagOf(result);
  if (result.outData === undefined || tag === undefined || tag.length !== AE_TAG_BYTES) {
    return '';
  }
  const sealed = new Uint8Array(result.outData.length + tag.length);
  sealed.set(result.outData);
  sealed.set(tag, result.outData.length);
  return B64.encodeToStringSync(iv) + '.' + B64.encodeToStringSync(sealed);
}

export async function decryptSecret(stored: string): Promise<string> {
  if (stored.length === 0) {
    return '';
  }
  try {
    const parts: string[] = stored.split('.');
    if (parts.length !== 2) {
      return '';
    }
    const iv: Uint8Array = B64.decodeSync(parts[0]);
    const sealed: Uint8Array = B64.decodeSync(parts[1]);
    if (sealed.length <= AE_TAG_BYTES) {
      return '';
    }
    const cipher: Uint8Array = sealed.subarray(0, sealed.length - AE_TAG_BYTES);
    const tag: Uint8Array = sealed.subarray(sealed.length - AE_TAG_BYTES);
    const options = cipherOptions(iv);
    if (options.properties === undefined) options.properties = [];
    options.properties.push(param(huks.HuksTag.HUKS_TAG_AE_TAG, tag));
    options.inData = cipher;
    const session = await huks.initSession(KEY_ALIAS, cipherOptions(iv));
    await huks.updateSession(session.handle, cipherOptions(iv));
    const result = await huks.finishSession(session.handle, options);
    return result.outData === undefined ? '' : DECODER.decodeToString(result.outData);
  } catch (_error) {
    return '';
  }
}
