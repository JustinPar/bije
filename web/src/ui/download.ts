import type { Message } from '../lib/api/types'
import { savedPhotoName } from '../lib/logic/menu'
import { VIDEO_TEXT } from '../lib/logic/video'
import type { SavedMedia } from '../lib/store/savedMedia.svelte'

/** « Enregistrer la photo » (#93): the browser downloads `GET /media/{id}` (same origin, the session
 * cookie goes with it) as `Bije-….jpg`, named after the message's date. */
export function downloadPhoto(mediaId: string, date: Date, mime?: string | null) {
  download(mediaId, savedPhotoName(date, mime))
}

/** « Enregistrer le fichier »: the file of a file message, under its name (the server also sends it as an
 * attachment with that name). */
export function downloadFile(mediaId: string, name: string) {
  download(mediaId, name)
}

/** A message's photo, GIF or video (menu, « Médias »), then « Déjà enregistrée » in this browser. false: nothing to
 *  save. A video is saved as `video.mp4` (the server stores every video as MP4). */
export function saveMessagePhoto(message: Message, saved: SavedMedia): boolean {
  if (!message.media_id) return false
  if (message.kind === 'video') download(message.media_id, VIDEO_TEXT.fileName)
  else downloadPhoto(message.media_id, new Date(message.created_at), message.image?.mime)
  saved.mark(message.media_id)
  return true
}

/** A message's file (menu, « Fichiers »), then « Déjà enregistré » in this browser. false: nothing to save. */
export function saveMessageFile(message: Message, saved: SavedMedia): boolean {
  if (!message.media_id || !message.file) return false
  downloadFile(message.media_id, message.file.name)
  saved.mark(message.media_id)
  return true
}

function download(mediaId: string, name: string) {
  const link = document.createElement('a')
  link.href = `/media/${mediaId}`
  link.download = name
  document.body.append(link)
  link.click()
  link.remove()
}
