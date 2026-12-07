import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { fileDetails, filePreview, fileProblem, fileTypeLabel, formatFileSize, MAX_FILE_BYTES, shortFileName } from './file'

// Shared with the other clients: contract/cases/files.json.
const cases: { sizes: { bytes: number; label: string }[]; types: { name: string; label: string }[] } =
  JSON.parse(readFileSync(new URL('../../../../contract/cases/files.json', import.meta.url), 'utf8'))

describe('file texts', () => {
  it('sizes follow the shared cases', () => {
    for (const { bytes, label } of cases.sizes) expect(formatFileSize(bytes), String(bytes)).toBe(label)
  })

  it('types follow the shared cases', () => {
    for (const { name, label } of cases.types) expect(fileTypeLabel(name), name).toBe(label)
  })

  it('the card line, the preview', () => {
    expect(fileDetails('rapport.pdf', 1_234_567)).toBe('PDF · 1,2 Mo')
    expect(fileDetails('notes', 820)).toBe('Fichier · 820 o')
    expect(filePreview('rapport.pdf')).toBe('📎 rapport.pdf')
    expect(filePreview(null)).toBe('📎 fichier')
    expect(filePreview(undefined)).toBe('📎 fichier')
  })

  it('refuses a file too large or empty', () => {
    expect(fileProblem(MAX_FILE_BYTES)).toBeNull()
    expect(fileProblem(1)).toBeNull()
    expect(fileProblem(MAX_FILE_BYTES + 1)).toBe('Ce fichier est trop gros : 25 Mo au plus.')
    expect(fileProblem(0)).toBe('Ce fichier est vide.')
  })

  it('cuts a long name in the middle, keeping its end', () => {
    expect(shortFileName('rapport.pdf')).toBe('rapport.pdf')
    expect(shortFileName('a'.repeat(60))).toBe('a'.repeat(60))
    const cut = shortFileName(`${'a'.repeat(80)}-fin.pdf`)
    expect(Array.from(cut)).toHaveLength(60)
    expect(cut).toMatch(/^a+…a*-fin\.pdf$/)
    expect(shortFileName('😀'.repeat(10) + '.txt', 7)).toBe('😀😀😀😀…xt')
  })
})
