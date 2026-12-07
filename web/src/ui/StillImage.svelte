<script lang="ts">
  /** The first frame of an animated image, drawn on a canvas: an `<img>` cannot be paused (#13). */
  /** `blob`: bytes already in memory (a GIF not sent yet): the CSP's connect-src does not allow fetching a blob: URL. */
  let { src = '', blob = null }: { src?: string; blob?: Blob | null } = $props()
  let canvas = $state<HTMLCanvasElement>()

  $effect(() => {
    const target = canvas
    if (!target) return
    let cancelled = false
    const controller = new AbortController()
    const bytes = blob ? Promise.resolve(blob) : fetch(src, { credentials: 'same-origin', signal: controller.signal })
      .then((r) => (r.ok ? r.blob() : Promise.reject(new Error(String(r.status)))))
    bytes
      .then((blob) => createImageBitmap(blob))
      .then((bitmap) => {
        if (cancelled) return bitmap.close()
        target.width = bitmap.width
        target.height = bitmap.height
        target.getContext('2d')?.drawImage(bitmap, 0, 0)
        bitmap.close()
      })
      .catch(() => {})
    return () => {
      cancelled = true
      controller.abort()
    }
  })
</script>

<canvas bind:this={canvas} aria-hidden="true"></canvas>

<style>
  canvas { display: block; width: 100%; height: 100%; object-fit: cover; background: var(--hover); }
</style>
