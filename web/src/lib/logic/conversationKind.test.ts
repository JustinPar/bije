import { describe, expect, it } from 'vitest'
import { conversationKind, KIND_LABEL, VISIBILITY_HELP, VISIBILITY_LABEL, visibilityOf } from './conversationKind'

describe('conversationKind', () => {
  it('tells direct messages, private groups and public groups apart', () => {
    expect(conversationKind('direct', 'private')).toBe('direct')
    expect(conversationKind('group', 'private')).toBe('privateGroup')
    expect(conversationKind('group', 'public')).toBe('publicGroup')
  })
  it('reads a missing visibility (older server) as private', () => {
    expect(conversationKind('group', undefined)).toBe('privateGroup')
    expect(conversationKind('group', null)).toBe('privateGroup')
  })
  it("a Bijou's discussion shows its calendar, whatever its visibility", () => {
    expect(conversationKind('group', 'private', 'b1')).toBe('bijou')
    expect(conversationKind('group', 'public', 'b1')).toBe('bijou')
    expect(conversationKind('group', 'private', null)).toBe('privateGroup')
    expect(KIND_LABEL.bijou).toBe('discussion de Bijou')
  })
  it('a direct conversation stays a direct message whatever it says', () => {
    expect(conversationKind('direct', 'public')).toBe('direct')
  })
  it('names each kind for screen readers', () => {
    expect(KIND_LABEL[conversationKind('direct')]).toBe('message direct')
    expect(KIND_LABEL[conversationKind('group')]).toBe('groupe privé')
    expect(KIND_LABEL[conversationKind('group', 'public')]).toBe('groupe public')
  })
})

describe('visibilityOf', () => {
  it('is private unless a group says public', () => {
    expect(visibilityOf({ kind: 'group', visibility: 'public' })).toBe('public')
    expect(visibilityOf({ kind: 'group', visibility: 'private' })).toBe('private')
    expect(visibilityOf({ kind: 'group' })).toBe('private')
    expect(visibilityOf({ kind: 'direct', visibility: 'public' })).toBe('private')
  })
  it('has a label and a help sentence for each', () => {
    expect(VISIBILITY_LABEL.public).toBe('Groupe public')
    expect(VISIBILITY_LABEL.private).toBe('Groupe privé')
    expect(VISIBILITY_HELP.public).toBe("Tout le monde sur Bije peut le trouver, le rejoindre et lire tout l'historique.")
    expect(VISIBILITY_HELP.private).toBe('Seules les personnes que tu ajoutes peuvent y entrer.')
  })
})
