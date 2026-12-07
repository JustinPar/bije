// Svelte action on the end of a list: `onVisible` once it comes into view (the next page). Watched again when the
// parameters change (`count`, after each page), in case the end is still in view.

export interface NearEndParams {
  count: number
  onVisible: () => void
}

export function nearEnd(node: HTMLElement, params: NearEndParams) {
  let latest = params
  if (typeof IntersectionObserver === 'undefined') return {}
  const observer = new IntersectionObserver(([entry]) => {
    if (entry.isIntersecting) latest.onVisible()
  })
  observer.observe(node)
  return {
    update(next: NearEndParams) {
      latest = next
      observer.unobserve(node)
      observer.observe(node)
    },
    destroy() {
      observer.disconnect()
    },
  }
}
