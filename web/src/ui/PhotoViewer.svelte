<script lang="ts">
  import { savedPhotoName } from '../lib/logic/menu'
  import { VIDEO_TEXT } from '../lib/logic/video'
  import { voicePlayback } from './voicePlayback.svelte'

  /** `date`: the message's, for the saved file's name (#93). */
  /** `label`: what screen readers hear, « Photo » by default (an avatar names its person or group, #28). */
  /** `onSave`: the download was asked (a message's photo is then « Déjà enregistrée », an avatar is not marked). */
  /** `video`: a video message (docs/superpowers/specs/2026-11-12-video-messages-design.md), played at once with the
   *  browser's controls, streamed from `GET /media/{id}` (the session cookie goes with it); `poster`: it has a still. */
  let { mediaId, date, mime = null, animated = false, label = null, video = null, onSave, onClose }: {
    mediaId: string; date: Date; mime?: string | null; animated?: boolean; label?: string | null; video?: { poster: boolean } | null
    onSave?: () => void; onClose: () => void
  } = $props()

  const saveLabel = $derived(video ? VIDEO_TEXT.save : animated ? 'Enregistrer le GIF' : 'Enregistrer la photo')
  const savedName = $derived(video ? VIDEO_TEXT.fileName : savedPhotoName(date, mime))
  let failed = $state(false)

  // A voice message playing stops: the video has sound.
  $effect(() => {
    if (video) voicePlayback.stop()
  })

  // In the capture phase: an Escape closes the photo only, not the panel it was opened from.
  function key(event: KeyboardEvent) {
    if (event.key !== 'Escape') return
    event.stopPropagation()
    onClose()
  }
</script>

<svelte:window onkeydowncapture={key} />

<div class="viewer" role="dialog" aria-modal="true" aria-label={label ?? (video ? VIDEO_TEXT.word : animated ? 'GIF' : 'Photo')} tabindex="-1" onclick={onClose} onkeydown={key}>
  {#if video}
    {#if failed}
      <p class="failed" role="alert">{VIDEO_TEXT.playFailed}</p>
    {:else}
      <!-- svelte-ignore a11y_media_has_caption (the people's own videos have no captions) -->
      <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions (a click on the controls must not close) -->
      <video src="/media/{mediaId}" poster={video.poster ? `/media/${mediaId}/thumb` : undefined} controls autoplay playsinline
        onclick={(e) => e.stopPropagation()} onerror={() => (failed = true)} data-testid="video-player"></video>
    {/if}
  {:else}
    <img src="/media/{mediaId}" alt="" class:avatar={label !== null} />
  {/if}
  <a class="save" href="/media/{mediaId}" download={savedName} onclick={(e) => { e.stopPropagation(); onSave?.() }} title={saveLabel} aria-label={saveLabel}>
    <svg viewBox="0 0 24 24" width="18" height="18" aria-hidden="true"><path d="M12 3v12m0 0-5-5m5 5 5-5M5 21h14" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" /></svg>
  </a>
  <button class="close" onclick={onClose} aria-label="Fermer">✕</button>
</div>

<style>
  .viewer { position: fixed; inset: 0; z-index: 60; background: rgb(0 0 0 / 0.9); display: grid; place-items: center; }
  img, video { max-width: 94vw; max-height: 94vh; object-fit: contain; }
  video { background: #000; }
  .failed { color: #fff; margin: 0; }
  /* An avatar (#28) is often a small file (a group photo is at most 1,024 px): shown large anyway. */
  img.avatar { min-width: min(360px, 94vw); border-radius: 12px; }
  /* White icon on a dark disc with a light ring: readable on a light photo as on the dark backdrop. */
  .save, .close { position: absolute; top: 16px; width: 38px; height: 38px; border-radius: 50%; border: 1px solid rgb(255 255 255 / 0.4); background: rgb(0 0 0 / 0.6); color: #fff; font-size: 16px; display: grid; place-items: center; cursor: pointer; transition: background 0.12s, border-color 0.12s, transform 0.12s; }
  .save { right: 62px; }
  .close { right: 16px; }
  .save:hover, .close:hover, .save:focus-visible, .close:focus-visible { background: rgb(0 0 0 / 0.9); border-color: #fff; transform: scale(1.08); outline: none; }
</style>
