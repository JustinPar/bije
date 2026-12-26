// What the menu of a message offers (port of the iOS menu, #23): reactions, Répondre, Copier,
// Qui a lu, Enregistrer la photo (#93) or le fichier, Modifier, Supprimer. Only acknowledged messages that are neither deleted nor system lines have a
// menu (ReplyRule.acceptsReplies); a send still pending or failed has none.

import type { Message } from '../api/types'
import { offersSave } from './savePhotos'
import { offersTranslation } from './privateTranslation'

export interface MenuActions {
  react: boolean
  reply: boolean
  copy: boolean
  /** « Qui a lu » (docs/superpowers/specs/2026-10-14-read-by-design.md): on mine and on the others'. */
  readBy: boolean
  /** A photo already uploaded and not saved in this browser yet (`offersSave`). */
  save: boolean
  /** The file of a file message, already uploaded. */
  saveFile: boolean
  edit: boolean
  delete: boolean
  /** « Terminer le sondage »: an open poll, for its author or a group admin. */
  closePoll: boolean
  /** « 🌐 Traduire » and « 🌐 Traduire en… » (« Traduction privée »): a text, a caption or a transcript, not translated yet. */
  translate: boolean
  /** « Masquer la traduction »: the message is translated for me. */
  hideTranslation: boolean
  /** « Signaler » (#3): a message of someone else (the AI's and bije_app's too), neither deleted nor a system line nor
   * still unsent (an outbox item is no `Message` and has no menu). */
  report: boolean
}

/** `voiceTake`: the composer holds a voice take (recording or review), so nothing can be edited (#14).
 * `groupAdmin`: I am an admin of the group, so I may end anyone's poll. `saved`: the photo is already saved
 * in this browser, « Enregistrer la photo » is left out. `selfChat`: the conversation with myself (« Toi »), where
 * nobody else can read, so « Qui a lu » is left out. `translated`: I hold a private translation of it. */
export function menuActions(message: Message | null, me: string, voiceTake = false, groupAdmin = false, saved = false, selfChat = false, translated = false): MenuActions | null {
  if (!message || message.kind === 'system' || message.deleted_at) return null
  const mine = message.author_id === me
  return {
    react: true,
    reply: true,
    copy: message.body.length > 0 && message.kind !== 'poll' && message.kind !== 'bijou',
    readBy: !selfChat,
    save: offersSave(message, saved),
    saveFile: message.kind === 'file' && message.media_id !== null && !!message.file,
    edit: mine && (message.kind === 'text' || message.kind === 'image' || message.kind === 'file' || message.kind === 'video') && !voiceTake,
    delete: mine,
    closePoll: message.kind === 'poll' && !!message.poll && message.poll.closed_at === null && (mine || groupAdmin),
    translate: !translated && offersTranslation(message),
    hideTranslation: translated,
    report: !mine && !message.deleted_at,
  }
}

/** An edit can be saved: a text needs words, the caption of a photo, a file or a video may be emptied. */
export function canSaveEdit(kind: Message['kind'], text: string): boolean {
  return kind === 'image' || kind === 'file' || kind === 'video' || text.trim().length > 0
}

/** `Bije-2026-10-12-163005.jpg` (`.gif`, `.webp` for an animated image, #13): the name of a saved photo,
 * after the message's date in local time (the moment of saving for a profile photo). The bytes are those
 * of `GET /media/{id}`, as stored. */
export function savedPhotoName(date: Date, mime?: string | null): string {
  const two = (n: number) => String(n).padStart(2, '0')
  const day = `${date.getFullYear()}-${two(date.getMonth() + 1)}-${two(date.getDate())}`
  const ext = mime === 'image/gif' ? 'gif' : mime === 'image/webp' ? 'webp' : 'jpg'
  return `Bije-${day}-${two(date.getHours())}${two(date.getMinutes())}${two(date.getSeconds())}.${ext}`
}
