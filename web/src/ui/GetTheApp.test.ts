// @vitest-environment jsdom
import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, render, screen } from '@testing-library/svelte'
import GetTheApp from './GetTheApp.svelte'

afterEach(cleanup)

describe('GetTheApp', () => {
  it("a Bijou's link says how to open it in the app already installed", () => {
    render(GetTheApp, { code: null, bijou: true })
    expect(screen.getByTestId('get-the-app-bijou').textContent).toContain('Ouvrir dans Bije')
  })

  it('any other page does not', () => {
    render(GetTheApp, { code: '9f86d081884c7d65' })
    expect(screen.queryByTestId('get-the-app-bijou')).toBeNull()
    expect(screen.getByText(/\/invite\/9f86d081884c7d65$/)).toBeTruthy()
  })
})
