// The « ↓ » button of a conversation (#3, port of JumpToLatest.swift): shown once the newest message
// left the screen, with the number of messages of others that arrived since.

export class JumpToLatest {
  /** Highest seq the server acknowledged when the newest row left the screen; null while it is on screen. */
  private baseline: number | null = null

  get visible(): boolean {
    return this.baseline !== null
  }

  /** `latestSeq`: the highest acknowledged seq at that moment (null: none yet). */
  newestLeftScreen(latestSeq: number | null): void {
    if (this.baseline === null) this.baseline = latestSeq ?? 0
  }

  newestCameOnScreen(): void {
    this.baseline = null
  }

  /** Rows in any order; a pending send has no seq. */
  newCount(rows: { seq: number | null; mine: boolean; kind: string }[]): number {
    const baseline = this.baseline
    if (baseline === null) return 0
    return rows.filter((r) => !r.mine && r.kind !== 'system' && (r.seq ?? 0) > baseline).length
  }
}

export function jumpLabel(count: number): string {
  if (count <= 0) return 'Aller aux derniers messages'
  return `Aller aux derniers messages, ${count} ${count === 1 ? 'nouveau message' : 'nouveaux messages'}`
}
