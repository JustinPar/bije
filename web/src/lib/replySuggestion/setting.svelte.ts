// « Suggestions de réponse » (#217): a setting of this browser only, off by default, and the one center that holds
// the suggestions of every conversation. Storage may be refused (private window): the setting then lasts the visit.
import { chromeSuggester } from './chromeModel'
import { SuggestionCenter } from './center.svelte'

export const REPLY_SUGGESTIONS_KEY = 'bije.replySuggestions'

function stored(): boolean {
  try {
    return localStorage.getItem(REPLY_SUGGESTIONS_KEY) === '1'
  } catch {
    return false
  }
}

class ReplySuggestionSetting {
  enabled = $state(stored())

  set(value: boolean): void {
    this.enabled = value
    try {
      if (value) localStorage.setItem(REPLY_SUGGESTIONS_KEY, '1')
      else localStorage.removeItem(REPLY_SUGGESTIONS_KEY)
    } catch {
      // Kept for this visit only.
    }
  }
}

export const replySuggestionSetting = new ReplySuggestionSetting()

export const replySuggestions = new SuggestionCenter(chromeSuggester)
