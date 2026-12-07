// Which animated bubbles play (#13): those on screen, the 3 newest, even with « réduire les animations ».
import { playingAnimated } from '../lib/logic/animated'

class AnimatedPlayback {
  private visible = $state<Record<string, number>>({})
  playing = $derived(playingAnimated(Object.entries(this.visible).map(([id, order]) => ({ id, order }))))

  show(id: string, order: number): void {
    this.visible[id] = order
  }

  hide(id: string): void {
    delete this.visible[id]
  }
}

export const playback = new AnimatedPlayback()

/** Svelte action on an animated bubble: it competes for a place while on screen. */
export function watchAnimated(node: HTMLElement, params: { id: string; order: number }) {
  let current = params
  if (typeof IntersectionObserver === 'undefined') {
    playback.show(current.id, current.order)
    return { update(next: { id: string; order: number }) { playback.hide(current.id); current = next; playback.show(next.id, next.order) }, destroy() { playback.hide(current.id) } }
  }
  let visible = false
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting
    if (visible) playback.show(current.id, current.order)
    else playback.hide(current.id)
  })
  observer.observe(node)
  return {
    // A send acknowledged gets its seq: same place in the race, new order.
    update(next: { id: string; order: number }) {
      playback.hide(current.id)
      current = next
      if (visible) playback.show(next.id, next.order)
    },
    destroy() {
      observer.disconnect()
      playback.hide(current.id)
    },
  }
}
