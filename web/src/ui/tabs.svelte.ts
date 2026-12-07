// One active tab (spec §5): the server keeps one live connection per device, and every tab of a
// browser is the same device. The newest tab takes over; the others say so and offer « Utiliser ici ».

export class TabGuard {
  active = $state(true)
  private id = crypto.randomUUID()
  private channel: BroadcastChannel | null = typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel('bije-tabs')

  constructor(private onActive: () => void, private onInactive: () => void) {
    if (this.channel) {
      this.channel.onmessage = (event) => {
        if (event.data?.type === 'claim' && event.data.id !== this.id && this.active) {
          this.active = false
          this.onInactive()
        }
      }
    }
  }

  claim(): void {
    this.channel?.postMessage({ type: 'claim', id: this.id })
    if (!this.active) {
      this.active = true
    }
    this.onActive()
  }

  close(): void {
    this.channel?.close()
  }
}
