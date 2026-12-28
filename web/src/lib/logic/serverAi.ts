// « L'IA du serveur » of « Mon serveur » (docs/superpowers/specs/2026-12-28-ai-providers-design.md): the administrator
// picks the provider, its model and its key. The server never gives the key back: the page only knows there is one.

import { ApiError } from '../api/client'
import type { AiFailureKind, AiProviderInfo, AiSettings, AiSettingsRequest, AiTest, AiUsage } from '../api/types'

export const SERVER_AI_TEXT = {
  title: 'L’IA du serveur',
  intro: 'Le modèle qui répond à @ia, résume, traduit et cherche.',
  provider: 'Fournisseur',
  none: 'Aucune IA',
  model: 'Modèle',
  address: 'Adresse',
  key: 'Clé',
  keyOptional: 'Clé (facultative)',
  keySaved: 'Enregistrée. Écris pour la remplacer.',
  keyHint: 'Chiffrée sur le serveur, jamais réaffichée.',
  keyLost: 'La clé enregistrée n’est plus lisible par le serveur. Saisis-la à nouveau.',
  search: 'Accès à internet',
  searchHint: '@ia peut chercher sur le web.',
  pagesHint: '@ia peut lire les pages dont le lien est dans la conversation, sans chercher sur le web.',
  code: 'Exécuter du code',
  codeHint: 'Pour calculer juste, dans un espace isolé chez le fournisseur.',
  test: 'Tester',
  save: 'Enregistrer',
  saveAnyway: 'Enregistrer quand même',
  busy: 'Je demande un mot au modèle…',
  saved: 'Enregistré.',
  reset: 'Revenir aux réglages du serveur',
  resetTitle: 'Revenir aux réglages du serveur ?',
  resetMessage: 'Le fournisseur et la clé choisis ici sont oubliés. L’IA reprend les variables AI_… du serveur ; sans elles, il n’y a plus d’IA.',
  fromEnv: 'Réglée pour l’instant par les variables AI_… du serveur.',
  modelMissing: 'Choisis un modèle.',
  addressMissing: 'Indique l’adresse du serveur du modèle.',
  addressInvalid: 'L’adresse doit commencer par https://, ou http:// pour une machine de ton réseau privé.',
  keyMissing: 'Colle la clé de ce fournisseur.',
  keyAgain: 'Colle la clé à nouveau : le fournisseur ou l’adresse a changé.',
  keyInvalid: 'Cette clé contient une espace ou un caractère invalide.',
  invalid: 'Ces réglages ne sont pas valables.',
  offline: 'Pas de connexion au serveur.',
  timeout: 'Le serveur met trop de temps à répondre.',
  forbidden: 'Seul l’administrateur du serveur peut changer ces réglages.',
  failed: 'Enregistrement impossible. Réessaie plus tard.',
} as const

export interface ServerAiForm {
  /** An id of `providers`, or `none`. */
  provider: string
  model: string
  base_url: string
  /** What was typed: '' keeps the saved key when it still fits. */
  api_key: string
  web: boolean
  code: boolean
}

export function serverAiForm(settings: AiSettings): ServerAiForm {
  return { provider: settings.provider, model: settings.model, base_url: settings.base_url ?? '', api_key: '', web: settings.web, code: settings.code }
}

export function providerOf(settings: AiSettings, id: string): AiProviderInfo | null {
  return settings.providers.find((p) => p.id === id) ?? null
}

/** Another provider: its default model, and the saved one again when coming back to it. The typed key was for the other. */
export function withProvider(form: ServerAiForm, settings: AiSettings, id: string): ServerAiForm {
  if (id === settings.provider) return { ...form, provider: id, model: settings.model, base_url: settings.base_url ?? '', api_key: '' }
  const provider = providerOf(settings, id)
  return { ...form, provider: id, model: provider?.models[0] ?? '', base_url: '', api_key: '' }
}

function address(text: string): string {
  return text.trim().replace(/\/+$/, '')
}

/** The saved key goes on being used: same provider, same address (the server refuses it anywhere else). */
export function keepsKey(form: ServerAiForm, settings: AiSettings): boolean {
  return settings.has_key && !settings.key_lost && form.provider === settings.provider && address(form.base_url) === address(settings.base_url ?? '')
}

/** What is missing or wrong before asking the server, null when nothing. */
export function serverAiProblem(form: ServerAiForm, settings: AiSettings): string | null {
  const provider = providerOf(settings, form.provider)
  if (!provider) return null
  if (provider.needs_url && address(form.base_url) === '') return SERVER_AI_TEXT.addressMissing
  if (provider.needs_url && !/^https?:\/\/[^\s/]/i.test(address(form.base_url))) return SERVER_AI_TEXT.addressInvalid
  if (form.model.trim() === '') return SERVER_AI_TEXT.modelMissing
  const key = form.api_key.trim()
  if (key === '' && provider.needs_key && !keepsKey(form, settings)) {
    if (settings.key_lost && form.provider === settings.provider) return SERVER_AI_TEXT.keyLost
    return SERVER_AI_TEXT.keyMissing
  }
  if (!/^[\x21-\x7e]*$/.test(key)) return SERVER_AI_TEXT.keyInvalid
  return null
}

/** The body of `PUT /server/ai` and `POST /server/ai/test`; `api_key` left out keeps the saved one, null means none. */
export function serverAiRequest(form: ServerAiForm, settings: AiSettings): AiSettingsRequest {
  const provider = providerOf(settings, form.provider)
  if (!provider) return { provider: 'none', web: form.web, code: form.code }
  const request: AiSettingsRequest = { provider: provider.id, model: form.model.trim(), web: form.web, code: form.code }
  if (provider.needs_url) request.base_url = address(form.base_url)
  const key = form.api_key.trim()
  if (key !== '') request.api_key = key
  else if (!keepsKey(form, settings)) request.api_key = null
  return request
}

export function serverAiChanged(form: ServerAiForm, settings: AiSettings): boolean {
  const was = serverAiForm(settings)
  return form.provider !== was.provider || form.model.trim() !== was.model || address(form.base_url) !== address(was.base_url)
    || form.api_key.trim() !== '' || form.web !== was.web || form.code !== was.code
}

const FAILURES: Record<AiFailureKind, string> = {
  quota: 'Plus de crédit chez le fournisseur, ou plafond de dépense atteint.',
  auth: 'Le fournisseur refuse la clé.',
  rate_limited: 'Trop de demandes pour ce compte. Réessaie dans un moment.',
  overloaded: 'Le fournisseur est en panne ou surchargé.',
  unreachable: 'Le serveur de Bije n’arrive pas à joindre cette adresse.',
  model: 'Ce modèle n’existe pas chez ce fournisseur, ou la clé n’y a pas accès.',
  too_long: 'Texte trop long pour ce modèle.',
  refused: 'Les règles du fournisseur ont bloqué la réponse.',
  rejected: 'Le fournisseur refuse la demande.',
  malformed: 'La réponse du fournisseur est illisible.',
  cancelled: 'La demande a été interrompue.',
  timeout: 'Le modèle n’a pas répondu à temps.',
  no_runtime: 'Il manque Node.js 22.13 ou plus récent sur le serveur de Bije, ou son programme d’IA.',
  crashed: 'Le programme d’IA du serveur de Bije s’est arrêté.',
}

/** In French; a kind added later: a general line. */
export function aiFailureText(kind: string): string {
  return FAILURES[kind as AiFailureKind] ?? 'L’IA ne répond pas.'
}

export interface AiTestLine {
  ok: boolean
  text: string
  /** The provider's own words, for the administrator. */
  detail: string | null
}

/** What the try gave; `asked`: the boxes ticked, which a model may refuse. */
export function aiTestLine(test: AiTest, asked: { web: boolean; code: boolean }): AiTestLine {
  if (!test.ok) return { ok: false, text: aiFailureText(test.kind ?? ''), detail: test.detail }
  const without = [asked.web && !test.web ? 'internet' : null, asked.code && !test.code ? 'exécution de code' : null].filter(Boolean)
  const seconds = (test.duration_ms / 1000).toLocaleString('fr-FR', { maximumFractionDigits: 1 })
  return { ok: true, text: `Le modèle répond (${seconds} s).${without.length ? ` Mais il fonctionne sans : ${without.join(', ')}.` : ''}`, detail: null }
}

/** « Aujourd'hui : 42 appels sur 1 000. 30 derniers jours : … »; null when nothing was counted (a self-hosted model). */
export function aiUsageLine(usage: AiUsage): string | null {
  if (usage.month === 0) return null
  const n = (value: number) => value.toLocaleString('fr-FR')
  const calls = (value: number) => `${n(value)} appel${value > 1 ? 's' : ''}`
  const today = usage.daily_limit === null ? calls(usage.today) : `${calls(usage.today)} sur ${n(usage.daily_limit)}`
  return `Aujourd’hui : ${today}. 30 derniers jours : ${calls(usage.month)}, ${n(usage.month_input_tokens)} tokens envoyés, ${n(usage.month_output_tokens)} reçus.`
}

/** French message for a refused try or change. */
export function serverAiError(e: unknown): string {
  if (!(e instanceof ApiError)) return SERVER_AI_TEXT.failed
  if (e.code === 'timeout') return SERVER_AI_TEXT.timeout
  if (e.status === 0) return SERVER_AI_TEXT.offline
  if (e.status === 403) return SERVER_AI_TEXT.forbidden
  if (e.status === 400) {
    if (e.message.startsWith('base_url')) return SERVER_AI_TEXT.addressInvalid
    if (e.message.startsWith('model')) return SERVER_AI_TEXT.modelMissing
    if (e.message.startsWith('api_key is required')) return SERVER_AI_TEXT.keyAgain
    if (e.message.startsWith('api_key')) return SERVER_AI_TEXT.keyInvalid
    return SERVER_AI_TEXT.invalid
  }
  return SERVER_AI_TEXT.failed
}
