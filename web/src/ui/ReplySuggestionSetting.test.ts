// @vitest-environment jsdom
import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, render, screen } from '@testing-library/svelte'
import { tick } from 'svelte'
import ReplySuggestionSetting from './ReplySuggestionSetting.svelte'

const global = globalThis as { LanguageModel?: unknown }

afterEach(() => {
  cleanup()
  delete global.LanguageModel
})

describe('ReplySuggestionSetting (#217)', () => {
  it('is not offered without an on-device model', async () => {
    render(ReplySuggestionSetting)
    await tick()
    await tick()
    expect(screen.queryByTestId('settings-reply-suggestions')).toBeNull()
  })

  it('is offered, off, when the model can be downloaded', async () => {
    global.LanguageModel = { availability: async () => 'downloadable' }
    render(ReplySuggestionSetting)
    const toggle = await screen.findByRole('checkbox', { name: /Suggestions de réponse/ })
    expect((toggle as HTMLInputElement).checked).toBe(false)
    expect(screen.getByText('Expérimental')).toBeTruthy()
  })
})
