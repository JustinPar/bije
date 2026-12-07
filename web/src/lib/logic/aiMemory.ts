// Texts and layout of the AI memory (docs/superpowers/specs/2026-10-15-ai-memory-design.md, « Clients »), the same on
// every client.
import type { AiMemory, AiMemoryItem, Uuid } from '../api/types'

export const AI_MEMORY = {
  title: "Mémoire de l'IA",
  help: "L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier.",
  backfillQuestion: "Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)",
  readHistory: "Lire l'historique",
  startNow: 'Partir de maintenant',
  disableMessage: "L'IA oubliera tout ce qu'elle a appris sur ce groupe.",
  disableConfirm: 'Désactiver et oublier',
  cancel: 'Annuler',
  row: "Ce que l'IA retient",
  people: 'Les gens',
  topics: 'Sujets en cours',
  dynamics: 'Ambiance du groupe',
  footer: 'Pour lui faire oublier quelque chose, écris « @ia oublie… »',
  empty: "L'IA n'a encore rien retenu.",
  disabled: "La mémoire de l'IA est désactivée.",
  unavailable: 'Le serveur ne gère pas encore ce réglage. Réessaie après sa mise à jour.',
} as const

/** Thousands apart with a narrow no-break space (U+202F), as in French: 1 200. */
export function grouped(n: number): string {
  const digits = String(Math.abs(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')
  return n < 0 ? `-${digits}` : digits
}

/** « L'IA lit l'historique… 1 200 / 2 000 ». */
export function backfillLabel(progress: { done: number; total: number }): string {
  return `L'IA lit l'historique… ${grouped(progress.done)} / ${grouped(progress.total)}`
}

/** How long ago a memory changed, in whole days elapsed (a date ahead counts 0). */
export function memoryAge(updatedAt: Date, now: Date): string {
  const days = Math.max(0, Math.floor((now.getTime() - updatedAt.getTime()) / 86_400_000))
  if (days === 0) return "aujourd'hui"
  if (days === 1) return 'hier'
  if (days < 7) return `il y a ${days} jours`
  if (days < 30) return days < 14 ? 'il y a 1 semaine' : `il y a ${Math.floor(days / 7)} semaines`
  if (days < 365) return `il y a ${Math.floor(days / 30)} mois`
  return days < 730 ? 'il y a 1 an' : `il y a ${Math.floor(days / 365)} ans`
}

export interface MemorySection {
  title: string
  /** « Les gens »: one group per person (subtitle = their name); the other sections: one group without subtitle. */
  groups: { id: string; subtitle: string | null; items: AiMemoryItem[] }[]
}

/** The sections to show, empty ones left out. `names`: user id → display name (unknown: « ? »). */
export function memorySections(memory: AiMemory, names: Record<Uuid, string>): MemorySection[] {
  const out: MemorySection[] = []
  const people = memory.people.filter((p) => p.items.length > 0).map((p) => ({ id: p.user_id, subtitle: names[p.user_id] ?? '?', items: p.items }))
  if (people.length) out.push({ title: AI_MEMORY.people, groups: people })
  if (memory.topics.length) out.push({ title: AI_MEMORY.topics, groups: [{ id: 'topics', subtitle: null, items: memory.topics }] })
  if (memory.dynamics.length) out.push({ title: AI_MEMORY.dynamics, groups: [{ id: 'dynamics', subtitle: null, items: memory.dynamics }] })
  return out
}
