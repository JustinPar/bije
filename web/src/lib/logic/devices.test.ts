import { describe, expect, it } from 'vitest'
import { deviceDetail, deviceTitle, sortedDevices } from './devices'
import type { Device } from '../api/types'

const device = (over: Partial<Device> = {}): Device => ({
  id: 'd1', name: 'Chrome sur macOS', has_push: false, created_at: '2026-10-01T08:00:00Z', last_seen_at: '2026-10-16T12:05:00Z', current: false, ...over,
})
const now = new Date('2026-10-16T15:00:00Z')

// Same lines as the iPhone's and Android's « Appareils » section.
describe('devices', () => {
  it('names a device', () => {
    expect(deviceTitle(device())).toBe('Chrome sur macOS')
    expect(deviceTitle(device({ name: null }))).toBe('Appareil sans nom')
    expect(deviceTitle(device({ name: '  ' }))).toBe('Appareil sans nom')
  })
  it('says when it was last seen and whether it gets pushes', () => {
    expect(deviceDetail(device(), now, 'Europe/Paris')).toBe('Vu 14:05 · push désactivé')
    expect(deviceDetail(device({ has_push: true, last_seen_at: '2026-10-15T09:00:00Z' }), now, 'Europe/Paris')).toBe('Vu Hier · push activé')
  })
  it('puts this device first, the others in the server’s order', () => {
    const list = [device({ id: 'a' }), device({ id: 'b', current: true }), device({ id: 'c' })]
    expect(sortedDevices(list).map((d) => d.id)).toEqual(['b', 'a', 'c'])
  })
})
