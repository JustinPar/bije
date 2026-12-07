import type { Device } from '../api/types'
import { listTimestamp } from './dates'

// Réglages, « Appareils »: the devices signed in to my account (`GET /devices`), as the apps list them.

export function deviceTitle(device: Device): string {
  return device.name?.trim() || 'Appareil sans nom'
}

/** « Vu 14:05 · push activé ». */
export function deviceDetail(device: Device, now: Date, timeZone?: string): string {
  return `Vu ${listTimestamp(new Date(device.last_seen_at), now, timeZone)} · push ${device.has_push ? 'activé' : 'désactivé'}`
}

/** This browser first, then the others in the server's order (oldest first). */
export function sortedDevices(devices: Device[]): Device[] {
  return [...devices.filter((d) => d.current), ...devices.filter((d) => !d.current)]
}
