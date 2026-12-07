<script lang="ts">
  import type { Voice } from '../lib/api/types'
  import { formatDuration, seekFraction, transcriptLine, transcriptState } from '../lib/logic/voice'
  import { voicePlayback } from './voicePlayback.svelte'

  // A voice message in its bubble (#14): ▶︎, a bar to click, the length (the position while
  // playing), then the transcript, or the summary past a minute. Expired: « Audio expiré ».
  let { mediaId, voice, durationMs, translatedTranscript = null, onError }: {
    mediaId: string | null
    voice: Voice | null
    durationMs: number
    /** My private translation of the transcript (« Traduction privée »): shown in its place. */
    translatedTranscript?: string | null
    /** « Impossible de lire ce vocal. »: shown by the conversation's banner. */
    onError?: (message: string) => void
  } = $props()

  let audio: HTMLAudioElement | undefined = $state()
  let playing = $state(false)
  let position = $state(0)
  let showsFull = $state(false)

  const expired = $derived(!!voice?.audio_expired || (!!mediaId && !!voicePlayback.expired[mediaId]))
  const transcript = $derived(translatedTranscript !== null ? { kind: 'text' as const, text: translatedTranscript } : transcriptState(voice, expired))
  const progress = $derived(durationMs > 0 ? Math.min(1, position / durationMs) : 0)

  // Another bubble started, or the conversation changed: pause.
  $effect(() => {
    if (mediaId && voicePlayback.current !== mediaId && audio && !audio.paused) audio.pause()
  })

  function play() {
    if (!audio || !mediaId || !voicePlayback.claim(mediaId)) return
    // A load or decode failure also fires `error` (`failed` below), which reports it.
    void audio.play().catch(() => {})
  }

  function toggle() {
    if (!audio) return
    if (audio.paused) play()
    else audio.pause()
  }

  function seekTo(fraction: number) {
    if (!audio || !mediaId) return
    audio.currentTime = (durationMs / 1000) * fraction
    position = durationMs * fraction
    if (audio.paused) play()
  }

  function clicked(event: MouseEvent) {
    const rect = (event.currentTarget as HTMLElement).getBoundingClientRect()
    seekTo(seekFraction(event.clientX - rect.left, rect.width))
  }

  function key(event: KeyboardEvent) {
    const step = 5_000 / Math.max(durationMs, 1)
    if (event.key === 'ArrowRight') seekTo(Math.min(1, progress + step))
    else if (event.key === 'ArrowLeft') seekTo(Math.max(0, progress - step))
    else return
    event.preventDefault()
  }

  /** The browser could not load or decode the file: gone (410), or another failure, reported. */
  async function failed() {
    playing = false
    if (!mediaId) return
    voicePlayback.release(mediaId)
    const message = await voicePlayback.failed(mediaId)
    if (message) onError?.(message)
  }
</script>

<div class="voice" data-testid="voice">
  {#if expired}
    <p class="expired">Audio expiré</p>
  {:else}
    <div class="player">
      <button class="play" onclick={toggle} disabled={!mediaId || voicePlayback.blocked} aria-label={playing ? 'Pause' : 'Écouter le vocal'} title={playing ? 'Pause' : 'Écouter le vocal'}>
        {#if playing}
          <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M7 5h4v14H7zm6 0h4v14h-4z"/></svg>
        {:else}
          <svg viewBox="0 0 24 24" width="18" height="18"><path fill="currentColor" d="M8 5v14l11-7z"/></svg>
        {/if}
      </button>
      <div class="track" role="slider" tabindex="0" aria-label="Position" aria-valuemin={0} aria-valuemax={100}
        aria-valuenow={Math.round(progress * 100)} onclick={clicked} onkeydown={key}>
        <div class="fill" style:width="{progress * 100}%"></div>
      </div>
      <span class="time">{formatDuration(playing || position > 0 ? position : durationMs)}</span>
      {#if mediaId}
        <audio bind:this={audio} src="/media/{mediaId}" preload="none"
          onplay={() => (playing = true)}
          onpause={() => (playing = false)}
          onended={() => { playing = false; position = 0; if (mediaId) voicePlayback.release(mediaId) }}
          ontimeupdate={() => { if (audio) position = audio.currentTime * 1000 }}
          onerror={failed}></audio>
      {/if}
    </div>
  {/if}
  {#if transcript.kind === 'summary'}
    <p class="transcript" data-testid="voice-transcript">{transcriptLine(transcript)}</p>
    {#if showsFull}<p class="transcript">{transcript.full}</p>{/if}
    <button class="more" onclick={() => (showsFull = !showsFull)}>{showsFull ? 'Masquer la transcription' : 'Voir la transcription'}</button>
  {:else}
    <p class="transcript" class:muted={transcript.kind !== 'text'} data-testid="voice-transcript">{transcriptLine(transcript)}</p>
  {/if}
</div>

<style>
  .voice { display: grid; gap: 4px; min-width: 220px; }
  .player { display: flex; align-items: center; gap: 8px; }
  .play { width: 32px; height: 32px; border-radius: 50%; border: 0; background: rgb(127 127 127 / 0.2); color: inherit; display: grid; place-items: center; flex: none; }
  .play:disabled { opacity: 0.4; }
  .track { flex: 1; height: 24px; display: flex; align-items: center; cursor: pointer; position: relative; }
  .track::before { content: ''; position: absolute; left: 0; right: 0; height: 4px; border-radius: 2px; background: currentColor; opacity: 0.3; }
  .fill { position: relative; height: 4px; border-radius: 2px; background: currentColor; }
  .time { font-size: 0.75em; font-variant-numeric: tabular-nums; opacity: 0.8; }
  .expired { margin: 0; font-size: 0.85em; opacity: 0.8; }
  .transcript { margin: 0; font-size: 0.9em; white-space: pre-wrap; }
  .transcript.muted { font-style: italic; opacity: 0.8; }
  .more { justify-self: start; border: 0; background: none; padding: 0; color: inherit; font-weight: 600; font-size: 0.82em; text-decoration: underline; }
</style>
