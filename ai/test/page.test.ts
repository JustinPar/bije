import assert from 'node:assert/strict';
import { test } from 'node:test';
import { pagesAsText, pageText } from '../src/page.ts';

const long = 'Une phrase de l’article. '.repeat(30);

test('the title, then the article alone, without menus nor scripts', async () => {
  const html = `<!doctype html><html><head><title>Le &eacute;t&eacute; &amp; moi</title><script>if (a < b) {}</script><style>p{}</style></head>
    <body><nav><a href="/">Accueil</a></nav><article><h1>L’été</h1><p>${long}</p><ul><li>un</li><li>deux</li></ul>
    <table><tr><th>Ville</th><th>Temps</th></tr><tr><td>Lyon</td><td>32°</td></tr></table><aside>Lire aussi</aside></article><footer>Mentions</footer></body></html>`;
  const text = await pageText(html);
  assert.ok(text.startsWith('Le été & moi\n\n# L’été\n\nUne phrase'), text.slice(0, 80));
  assert.match(text, /- un\n- deux/);
  assert.match(text, /\| Ville \| Temps\n\| Lyon \| 32°/);
  assert.doesNotMatch(text, /Accueil|Lire aussi|Mentions|a < b|p\{\}/);
});

test('a page whose article is a mere teaser is read whole', async () => {
  assert.equal(await pageText('<article>Abonnez-vous</article><div>Le reste de la page</div>'), 'Abonnez-vous\n\nLe reste de la page');
});

test('a huge or hostile page neither blocks the other answers nor fills the memory', async () => {
  const fill = (s: string) => s.repeat(Math.ceil(2_000_000 / s.length));
  const pages = [
    `<table>${fill('<tr><td>abc</td><td>12</td></tr>')}`,
    fill(`${'<div>'.repeat(480)}x${'</div>'.repeat(480)}`),
    `${'<b>'.repeat(4900)}${fill('</i>x')}`,
    fill('<div>'),
  ];
  for (const html of pages) {
    const started = performance.now();
    const text = await pageText(html);
    assert.ok(performance.now() - started < 5_000, html.slice(0, 40));
    assert.ok(text.length <= 200_000);
  }
});

test('pagesAsText: web pages in any encoding become text, anything else is left alone', async () => {
  const answer = (body: string | Uint8Array<ArrayBuffer>, type: string, status = 200) =>
    pagesAsText(async () => new Response(body, { status, headers: { 'content-type': type } }))('https://example.org/');
  const page = await answer(new Uint8Array(Buffer.from('<meta charset="iso-8859-1"><p>été</p>', 'latin1')), 'text/html');
  assert.equal(await page.text(), 'été');
  assert.equal(page.headers.get('content-type'), 'text/plain; charset=utf-8');
  assert.equal(await (await answer('{"a":"<p>"}', 'application/json')).text(), '{"a":"<p>"}');
  assert.equal(await (await answer('<p>non</p>', 'text/html', 404)).text(), '<p>non</p>');
});
