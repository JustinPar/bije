import { describe, expect, it } from 'vitest'
import type { Settings } from '../api/types'
import {
  DEFAULT_SETTINGS, normalizedSettings, othersStylesChoice, othersStylesOptions, showOthersStylesIn,
  withConversationShowOthersStyles,
} from './settings'

describe('DEFAULT_SETTINGS', () => {
  it('hides the styles of others, with no choice per conversation', () => {
    expect(DEFAULT_SETTINGS).toEqual({ show_others_styles: false, conversations: [] })
  })
})

describe('normalizedSettings', () => {
  it('a server older than the choices per conversation leaves them out: none', () => {
    expect(normalizedSettings({ show_others_styles: true })).toEqual({ show_others_styles: true, conversations: [] })
  })

  it('keeps the ones the server sends', () => {
    const conversations = [{ conversation_id: 'c', show_others_styles: true }]
    expect(normalizedSettings({ show_others_styles: false, conversations })).toEqual({ show_others_styles: false, conversations })
  })
})

describe('showOthersStylesIn', () => {
  const settings = (general: boolean, here?: boolean): Settings => ({
    show_others_styles: general,
    conversations: [{ conversation_id: 'other', show_others_styles: !general }, ...(here === undefined ? [] : [{ conversation_id: 'c', show_others_styles: here }])],
  })

  it('my choice for the conversation wins over the general one, both ways', () => {
    expect(showOthersStylesIn(settings(false, true), 'c')).toBe(true)
    expect(showOthersStylesIn(settings(true, false), 'c')).toBe(false)
  })

  it('without a choice there, the general one applies (another conversation\'s does not)', () => {
    expect(showOthersStylesIn(settings(false), 'c')).toBe(false)
    expect(showOthersStylesIn(settings(true), 'c')).toBe(true)
  })

  it('settings unknown: the default, hidden', () => {
    expect(showOthersStylesIn(null, 'c')).toBe(false)
  })
})

describe('withConversationShowOthersStyles', () => {
  const base: Settings = { show_others_styles: false, conversations: [{ conversation_id: 'a', show_others_styles: true }] }

  it('sets, replaces and removes my choice for one conversation, leaving the others', () => {
    const set = withConversationShowOthersStyles(base, 'b', false)
    expect(set.conversations).toEqual([{ conversation_id: 'a', show_others_styles: true }, { conversation_id: 'b', show_others_styles: false }])
    expect(withConversationShowOthersStyles(set, 'b', true).conversations).toContainEqual({ conversation_id: 'b', show_others_styles: true })
    expect(withConversationShowOthersStyles(set, 'b', true).conversations).toHaveLength(2)
    expect(withConversationShowOthersStyles(set, 'b', null)).toEqual(base)
    expect(base.conversations).toHaveLength(1)
  })
})

describe('« Styles des autres » in a conversation\'s infos', () => {
  it('the first choice says what the general setting gives', () => {
    expect(othersStylesOptions(false).map((o) => o.label)).toEqual(['Comme dans Réglages (masqués)', 'Affichés', 'Masqués'])
    expect(othersStylesOptions(true)[0]).toEqual({ choice: 'general', label: 'Comme dans Réglages (affichés)' })
  })

  it('the current choice: none, shown or hidden', () => {
    const settings: Settings = { show_others_styles: true, conversations: [{ conversation_id: 'on', show_others_styles: true }, { conversation_id: 'off', show_others_styles: false }] }
    expect(othersStylesChoice(settings, 'c')).toBe('general')
    expect(othersStylesChoice(settings, 'on')).toBe('shown')
    expect(othersStylesChoice(settings, 'off')).toBe('hidden')
    expect(othersStylesChoice(null, 'on')).toBe('general')
  })
})
