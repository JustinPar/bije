// Mentions drawn over the Markdown runs (as the iPhone's `MarkdownText.highlightingMentions`): the
// ranges are found in the rendered text, a run is cut at their edges, and a mention that overlaps
// code is left alone.

import type { Span } from '../lib/logic/markdown'
import { mentionRanges } from '../lib/logic/mentions'

export interface Part extends Span {
  mention: boolean
}

export function withMentions(spans: Span[], names: string[]): Part[] {
  const text = spans.map((s) => s.text).join('')
  const starts: number[] = []
  let offset = 0
  for (const span of spans) {
    starts.push(offset)
    offset += span.text.length
  }
  const ranges = mentionRanges(text, names).filter(
    (r) => !spans.some((span, i) => span.code && starts[i] < r.end && starts[i] + span.text.length > r.start),
  )
  if (!ranges.length) return spans.map((s) => ({ ...s, mention: false }))
  const cuts = new Set<number>()
  for (const r of ranges) cuts.add(r.start).add(r.end)
  const parts: Part[] = []
  spans.forEach((span, i) => {
    const begin = starts[i]
    const end = begin + span.text.length
    const edges = [begin, ...[...cuts].filter((c) => c > begin && c < end).sort((a, b) => a - b), end]
    for (let k = 0; k < edges.length - 1; k++) {
      const piece = text.slice(edges[k], edges[k + 1])
      if (!piece) continue
      const mention = ranges.some((r) => r.start <= edges[k] && edges[k + 1] <= r.end)
      parts.push({ ...span, text: piece, mention })
    }
  })
  return parts
}
