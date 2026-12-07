// Port of ios/BijeKit/Tests/BijeKitTests/MarkdownDocumentTests.swift and InlineMarkdownTests.swift.
import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'vitest'
import { parseInline, parseMarkdown, type Block, type Span } from './markdown'

type Style = Partial<Omit<Span, 'text'>>
const S = (text: string, style: Style = {}): Span => ({
  text, bold: false, italic: false, strikethrough: false, code: false, link: null, ...style,
})
const blocks = (source: string): Block[] => parseMarkdown(source).blocks
const paragraph = (spans: Span[]): Block => ({ kind: 'paragraph', spans })
const heading = (level: 1 | 2 | 3, spans: Span[]): Block => ({ kind: 'heading', level, spans })
const quote = (spans: Span[]): Block => ({ kind: 'quote', spans })
const listItem = (marker: string, spans: Span[]): Block => ({ kind: 'listItem', marker, spans })
const codeBlock = (language: string | null, code: string): Block => ({ kind: 'codeBlock', language, code })
const inlinePlain = (source: string) => parseInline(source).map((s) => s.text).join('')

describe('MarkdownDocument: inline', () => {
  it('strikethrough', () => {
    expect(parseInline("c'est ~~faux~~ vrai")).toEqual([S("c'est "), S('faux', { strikethrough: true }), S(' vrai')])
    expect(parseInline('**~~les deux~~**')).toEqual([S('les deux', { bold: true, strikethrough: true })])
  })

  it('inline code is literal', () => {
    expect(parseInline('tape `ls *.txt_` puis')).toEqual([S('tape '), S('ls *.txt_', { code: true }), S(' puis')])
    expect(parseInline('(`b`)')).toEqual([S('('), S('b', { code: true }), S(')')])
    expect(parseInline('`code` ok')).toEqual([S('code', { code: true }), S(' ok')])
  })

  // Ruling: French apostrophes typed as backticks are not code (word-boundary rule).
  it('backticks inside words stay literal', () => {
    for (const sample of ['l`ami et l`autre', 'a`b`c']) {
      const document = parseMarkdown(sample)
      expect(document.blocks, sample).toEqual([paragraph([S(sample)])])
      expect(document.hasFormatting, sample).toBe(false)
    }
    expect(parseInline('j`ai `vu` l`autre')).toEqual([S('j`ai '), S('vu', { code: true }), S(' l`autre')])
  })

  it('markdown link', () => {
    expect(parseInline('voir [le site](https://exemple.fr/a_b) !'))
      .toEqual([S('voir '), S('le site', { link: 'https://exemple.fr/a_b' }), S(' !')])
    expect(parseInline('[**gras**](http://x.fr)')).toEqual([S('gras', { bold: true, link: 'http://x.fr' })])
  })

  it('bare URL is a link without trailing punctuation', () => {
    const url = 'https://exemple.fr/a_b_c?d=*e*f'
    expect(parseInline('https://exemple.fr/a_b_c?d=*e*f.')).toEqual([S(url, { link: url }), S('.')])
    expect(parseInline('(voir https://x.fr/page)'))
      .toEqual([S('(voir '), S('https://x.fr/page', { link: 'https://x.fr/page' }), S(')')])
    const wiki = 'https://fr.wikipedia.org/wiki/Paris_(France)'
    expect(parseInline('https://fr.wikipedia.org/wiki/Paris_(France), ok')).toEqual([S(wiki, { link: wiki }), S(', ok')])
  })

  // Shared with the other clients: contract/cases/links.json.
  it('schemeless links follow the shared cases', () => {
    const cases: { input: string; links: { text: string; url: string }[] }[] =
      JSON.parse(readFileSync(new URL('../../../../contract/cases/links.json', import.meta.url), 'utf8'))
    for (const { input, links } of cases) {
      const found: { text: string; url: string }[] = []
      for (const block of parseMarkdown(input).blocks) {
        if (block.kind === 'codeBlock') continue
        let previous: Span | null = null      // consecutive spans with the same link are one link
        for (const span of block.spans) {
          if (span.link === null) { previous = null; continue }
          const last = found[found.length - 1]
          if (previous && previous.link === span.link && last) last.text += span.text
          else found.push({ text: span.text, url: span.link })
          previous = span
        }
      }
      expect(found, input).toEqual(links)
    }
  })

  it('a schemeless link is not formatting', () => {
    expect(parseMarkdown('va sur www.exemple.fr').hasFormatting).toBe(false)
  })

  it('spans never cross a line break', () => {
    for (const sample of ['**a\r\nb**', '~~a\nb~~', '`a\nb`', '[a\nb](https://x.fr)', '*a\u2028b*']) {
      expect(inlinePlain(sample), sample).toBe(sample)
    }
  })

  // Review Focus 2: ordinary text keeps every character and gets no style.
  it('ordinary text stays as typed', () => {
    const samples = [
      'snake_case_word', '2 * 3 * 4', '**pas fermé', '~~pas fermé', 'a ~ b ~ c', '~x~', 'C:\\Users\\moi\\a_b',
      'a # b', '3 > 2', '1.5', '-5', 'bisous :-*', 'un ` seul', '``', '[lien](exemple.fr)',
      '[x](javascript:alert(1))', '[x](ftp://a.fr)', '[](https://x.fr)', '[a] (https://x.fr)',
      '#hashtag', '##', '#', '>pas de citation', '-pas une liste', '+33 6 12', '1.pas une liste',
      '12h30 : 2) ok', '```pas un bloc', 'a ``` b', 'http://', 'xhttps://x.fr', '*', '- ', '> ', '# ',
      '1. ', 'mot1. suite',
    ]
    for (const sample of samples) {
      const document = parseMarkdown(sample)
      expect(document.plainText, sample).toBe(sample)
      expect(document.hasFormatting, sample).toBe(false)
    }
  })

  it('plain paragraph round-trips every character', () => {
    const sample = 'Salut,\r\nça va ?\n\n\nfile_name.txt et 2 * 3\n'
    expect(blocks(sample)).toEqual([paragraph([S(sample)])])
    expect(parseMarkdown(sample).plainText).toBe(sample)
  })
})

describe('MarkdownDocument: blocks', () => {
  it('headings', () => {
    expect(blocks('# Titre\n## Sous *titre*\n### Petit\n#### Pas un titre')).toEqual([
      heading(1, [S('Titre')]),
      heading(2, [S('Sous '), S('titre', { italic: true })]),
      heading(3, [S('Petit')]),
      paragraph([S('#### Pas un titre')]),
    ])
  })

  it('consecutive quote lines form one block', () => {
    expect(blocks('> un\n> **deux**\nfin')).toEqual([
      quote([S('un\n'), S('deux', { bold: true })]),
      paragraph([S('fin')]),
    ])
  })

  it('lists', () => {
    expect(blocks('- pain\n* lait\n+ œufs\n1. un\n2) deux')).toEqual([
      listItem('•', [S('pain')]),
      listItem('•', [S('lait')]),
      listItem('•', [S('œufs')]),
      listItem('1.', [S('un')]),
      listItem('2)', [S('deux')]),
    ])
    // `* text` is a list item, not the start of an italic span.
    expect(blocks('* item*')).toEqual([listItem('•', [S('item*')])])
  })

  it('fenced code block is verbatim', () => {
    expect(blocks('avant\n```swift\nlet a = **b**\n  _x_\n```\naprès')).toEqual([
      paragraph([S('avant')]),
      codeBlock('swift', 'let a = **b**\n  _x_'),
      paragraph([S('après')]),
    ])
    expect(blocks('```\n```')).toEqual([codeBlock(null, '')])
  })

  it('unclosed fence keeps the rest unstyled', () => {
    expect(blocks('- **gras**\n```\n**pas gras**\n- pas une liste')).toEqual([
      listItem('•', [S('gras', { bold: true })]),
      paragraph([S('```\n**pas gras**\n- pas une liste')]),
    ])
    // The paragraph lines just before the fence join the unstyled rest (ruling, fix round 1).
    const source = '**gras**\n```\n**pas gras**'
    expect(blocks(source)).toEqual([paragraph([S(source)])])
  })

  it('blank lines around blocks are dropped', () => {
    expect(blocks('Intro :\n\n- a')).toEqual([paragraph([S('Intro :')]), listItem('•', [S('a')])])
    expect(blocks('# T\n\nTexte')).toEqual([heading(1, [S('T')]), paragraph([S('Texte')])])
    expect(blocks('> cité\n\nfin')).toEqual([quote([S('cité')]), paragraph([S('fin')])])
    expect(blocks('# Titre\r\n\r\nTexte\n \nsuite\n\n## Deux\n')).toEqual([
      heading(1, [S('Titre')]),
      paragraph([S('Texte\n \nsuite')]),
      heading(2, [S('Deux')]),
    ])
  })

  // Ruling: a stray ``` line in ordinary text does not split the body.
  it('unclosed fence after a paragraph keeps one paragraph', () => {
    for (const sample of ['hello\n```', 'hello\r\nworld\r\n```\r\nmore']) {
      const document = parseMarkdown(sample)
      expect(document.blocks, sample).toEqual([paragraph([S(sample)])])
      expect(document.plainText).toBe(sample)
      expect(document.hasFormatting, sample).toBe(false)
    }
  })

  it('paragraph lines between blocks', () => {
    expect(blocks('Courses :\n- pain\nmerci\nbises')).toEqual([
      paragraph([S('Courses :')]),
      listItem('•', [S('pain')]),
      paragraph([S('merci\nbises')]),
    ])
  })
})

describe('MarkdownDocument: plain text, formatting flag, cache', () => {
  it('plain text strips markers', () => {
    const source = '# Titre\n> cité\n- un\n2. deux\n```\ncode **brut**\n```\n[lien](https://x.fr) `x` ~~y~~'
    expect(parseMarkdown(source).plainText).toBe('Titre\ncité\n• un\n2. deux\ncode **brut**\nlien x y')
  })

  it('hasFormatting', () => {
    expect(parseMarkdown('**a**').hasFormatting).toBe(true)
    expect(parseMarkdown('- a').hasFormatting).toBe(true)
    expect(parseMarkdown('`a`').hasFormatting).toBe(true)
    expect(parseMarkdown('[a](https://x.fr)').hasFormatting).toBe(true)
    // A bare URL is tappable but is not something the writer formatted.
    expect(parseMarkdown('voir https://x.fr').hasFormatting).toBe(false)
    expect(parseMarkdown('Salut !').hasFormatting).toBe(false)
  })

  it('cached parse returns the same document', () => {
    const first = parseMarkdown('**a**\n- b')
    const second = parseMarkdown('**a**\n- b')
    expect(second).toBe(first)
    expect(first.blocks).toEqual([paragraph([S('a', { bold: true })]), listItem('•', [S('b')])])
  })

  // Swift: testPreviewTextAndVoiceOverLabelHaveNoMarkers. Only the plain-text part belongs here (the
  // preview and the VoiceOver label are built elsewhere from it).
  it('preview text has no markers', () => {
    expect(parseMarkdown('# Courses\n- **pain**\n> [ici](https://x.fr)').plainText).toBe('Courses\n• pain\nici')
    expect(parseMarkdown('**RDV** à `12 h` ~~13 h~~, [plan](https://x.fr)').plainText).toBe('RDV à 12 h 13 h, plan')
  })
})

describe('InlineMarkdown', () => {
  it('bold and italic markers', () => {
    expect(parseInline('**gras**')).toEqual([S('gras', { bold: true })])
    expect(parseInline('__italique__')).toEqual([S('italique', { italic: true })])
    expect(parseInline('un *mot* et _un autre_ !'))
      .toEqual([S('un '), S('mot', { italic: true }), S(' et '), S('un autre', { italic: true }), S(' !')])
    expect(parseInline('**gras _et italique_**'))
      .toEqual([S('gras ', { bold: true }), S('et italique', { bold: true, italic: true })])
    expect(parseInline('(**oui**)')).toEqual([S('('), S('oui', { bold: true }), S(')')])
  })

  // Review Focus 2: ordinary text keeps every character and gets no style.
  it('plain text never loses characters', () => {
    const samples = [
      'snake_case_word', 'file_name.txt', '2 * 3 * 4 = 24', 'prix : 5*', 'a ** b', '**pas fermé',
      '_a_b', '*x\ny*', '****', 'https://exemple.fr/a_b_c?d=*e*f', 'C:\\dossier\\fichier',
      '`pas fermé [lien](exemple.fr) # titre', '👍 _', '* liste\n* encore', '',
    ]
    for (const sample of samples) {
      expect(inlinePlain(sample), sample).toBe(sample)
      expect(parseInline(sample).every((s) => !s.bold && !s.italic), sample).toBe(true)
    }
  })

  // Swift: testAttributedStringCarriesThePresentationIntents (the web renders spans, not an AttributedString).
  it('spans carry the styles', () => {
    expect(parseInline('salut **toi** _là_'))
      .toEqual([S('salut '), S('toi', { bold: true }), S(' '), S('là', { italic: true })])
  })

  // Swift: testPreviewTextDropsTheMarkers (the « 📷 » prefix belongs to the preview code).
  it('preview text drops the markers', () => {
    expect(inlinePlain('**RDV** à _midi_')).toBe('RDV à midi')
    expect(inlinePlain('*la* plage')).toBe('la plage')
    expect(inlinePlain('snake_case')).toBe('snake_case')
  })
})
