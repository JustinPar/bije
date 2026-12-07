// The browser's side of Web Push (#70) for the end-to-end tests, written with Node's crypto: an
// implementation independent of the server's (ring), so that a test that decrypts proves both agree.
import { createDecipheriv, createECDH, createPublicKey, hkdfSync, randomBytes, verify } from 'node:crypto'

const b64url = (bytes: Buffer) => bytes.toString('base64url')

/** A browser's key pair and secret, as `PushSubscription.toJSON()` gives them. */
export function browserKeys() {
  const ecdh = createECDH('prime256v1')
  ecdh.generateKeys()
  const auth = randomBytes(16)
  return { ecdh, auth, p256dh: b64url(ecdh.getPublicKey()), authB64: b64url(auth) }
}

const hkdf = (ikm: Buffer, salt: Buffer, info: Buffer, length: number) => Buffer.from(hkdfSync('sha256', ikm, salt, info, length))

/** RFC 8291 section 3.4 and RFC 8188: the payload of an `aes128gcm` body. */
export function decrypt(keys: ReturnType<typeof browserKeys>, body: Buffer): string {
  const salt = body.subarray(0, 16)
  const idLength = body[20]
  const asPublic = body.subarray(21, 21 + idLength)
  const record = body.subarray(21 + idLength)
  const secret = keys.ecdh.computeSecret(asPublic)
  const info = Buffer.concat([Buffer.from('WebPush: info\0'), keys.ecdh.getPublicKey(), asPublic])
  const ikm = hkdf(secret, keys.auth, info, 32)
  const cek = hkdf(ikm, salt, Buffer.from('Content-Encoding: aes128gcm\0'), 16)
  const nonce = hkdf(ikm, salt, Buffer.from('Content-Encoding: nonce\0'), 12)
  const decipher = createDecipheriv('aes-128-gcm', cek, nonce)
  decipher.setAuthTag(record.subarray(record.length - 16))
  const padded = Buffer.concat([decipher.update(record.subarray(0, record.length - 16)), decipher.final()])
  const end = padded.lastIndexOf(2) // the last record's delimiter, then zero padding
  return padded.subarray(0, end).toString('utf8')
}

/** Checks `vapid t=<JWT>, k=<key>` (RFC 8292) and returns the JWT's claims. */
export function vapidClaims(authorization: string, publicKey: string): Record<string, unknown> {
  const match = authorization.match(/^vapid t=([^,]+), k=(.+)$/)
  if (!match) throw new Error(`not a VAPID authorization: ${authorization}`)
  const [, jwt, k] = match
  if (k !== publicKey) throw new Error('the VAPID key is not the server key')
  const raw = Buffer.from(k, 'base64url')
  const key = createPublicKey({ key: { kty: 'EC', crv: 'P-256', x: b64url(raw.subarray(1, 33)), y: b64url(raw.subarray(33, 65)) }, format: 'jwk' })
  const [header, claims, signature] = jwt.split('.')
  const valid = verify('sha256', Buffer.from(`${header}.${claims}`), { key, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url'))
  if (!valid) throw new Error('bad VAPID signature')
  return JSON.parse(Buffer.from(claims, 'base64url').toString('utf8'))
}
