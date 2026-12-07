import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import type { User } from '../api/types'
import { listSearch } from './listSearch'

describe('listSearch', () => {
  // Shared with the other clients: contract/cases/list_search.json.
  const cases: {
    name: string; query: string
    conversations: { id: string; kind: 'direct' | 'group'; title: string }[]
    member_names: Record<string, string[]>; direct_partners: string[]
    directory: { id: string; display_name: string; kind: 'human' | 'bot' }[]
    directs: string[]; people: string[]; groups: { id: string; members: string[] }[]
  }[] = JSON.parse(readFileSync(new URL('../../../../contract/cases/list_search.json', import.meta.url), 'utf8'))
  it.each(cases.map((c) => [c.name, c] as const))('%s', (_, c) => {
    const directory: User[] = c.directory.map((u) => ({ ...u, avatar_media_id: null }))
    const found = listSearch(c.query, c.conversations, { memberNames: c.member_names, directPartners: new Set(c.direct_partners), directory })
    expect(found.directs.map((d) => d.id)).toEqual(c.directs)
    expect(found.people.map((p) => p.id)).toEqual(c.people)
    expect(found.groups.map((g) => ({ id: g.conversation.id, members: g.members }))).toEqual(c.groups)
  })

  it('never offers a deleted account', () => {
    const gone: User = { id: 'x', display_name: 'Martin', avatar_media_id: null, kind: 'human', deleted: true }
    expect(listSearch('martin', [], { memberNames: {}, directPartners: new Set(), directory: [gone] }).people).toEqual([])
  })

  it('never offers the system account bije_app (#213)', () => {
    const system: User = { id: 's', display_name: 'bije_app', avatar_media_id: null, kind: 'system' }
    expect(listSearch('bije', [], { memberNames: {}, directPartners: new Set(), directory: [system] }).people).toEqual([])
  })
})
