import assert from 'node:assert/strict';
import { test } from 'node:test';
import { cleanUrl, finalText, uniqueSources, withoutInlineCitations, withoutThinking } from '../src/answer.ts';
import { bareJson, strict } from '../src/schema.ts';

test('finalText: after the last tool, else everything', () => {
  const text = (t: string) => ({ type: 'text', text: t });
  assert.equal(finalText([text('Je cherche. '), { type: 'tool-call' }, { type: 'tool-result' }, text('Il fait '), { type: 'source' }, text('beau.')]), 'Il fait beau.');
  assert.equal(finalText([text('Il fait beau.'), { type: 'tool-call' }, { type: 'tool-result' }]), 'Il fait beau.');
  assert.equal(finalText([]), '');
});

test('cleanUrl keeps web addresses only, without their tracking', () => {
  assert.equal(cleanUrl('https://a.fr/x?id=3&utm_source=openai'), 'https://a.fr/x?id=3');
  assert.equal(cleanUrl('javascript:alert(1)'), undefined);
  assert.equal(cleanUrl('pas une adresse'), undefined);
});

test('uniqueSources: each page once, documents left out', () => {
  assert.deepEqual(uniqueSources([{ url: 'https://a.fr/', title: 'A' }, { url: 'https://a.fr/?utm_source=x' }, { title: 'doc.pdf' }, { url: 'https://b.fr/' }]), [{ url: 'https://a.fr/', title: 'A' }, { url: 'https://b.fr/' }]);
});

test('withoutInlineCitations: only the links listed after the answer go', () => {
  const sources = [{ url: 'https://a.fr/' }, { url: 'https://b.fr/' }];
  assert.equal(withoutInlineCitations('Oui ([a.fr](https://a.fr/), [b.fr](https://b.fr/)).', sources), 'Oui.');
  assert.equal(withoutInlineCitations('Voir ([le guide](https://c.fr/)).', sources), 'Voir ([le guide](https://c.fr/)).');
  assert.equal(withoutInlineCitations('Voir [a](https://a.fr/).', sources), 'Voir [a](https://a.fr/).');
});

test('strict closes the objects and drops the sizes, in the same order', () => {
  const schema = { type: 'object', properties: { op: { const: 'add' }, format: { type: 'string', maxLength: 5 }, sources: { type: 'array', items: { type: 'integer', minimum: 1 }, minItems: 1 } }, required: ['op', 'format', 'sources'] };
  assert.equal(
    JSON.stringify(strict(schema)),
    '{"type":"object","properties":{"op":{"const":"add"},"format":{"type":"string"},"sources":{"type":"array","items":{"type":"integer"}}},"required":["op","format","sources"],"additionalProperties":false}',
  );
});

test('bareJson finds the object in its wrapping', () => {
  assert.equal(bareJson('{"a":1}'), '{"a":1}');
  assert.equal(bareJson('Voici :\n```json\n{"a":1}\n```\nVoilà'), '{"a":1}');
  assert.equal(bareJson('rien'), 'rien');
});

test('withoutThinking: only the block at the start, once closed', () => {
  assert.equal(withoutThinking('<think>\nhmm\n</think>\n\nSalut'), 'Salut');
  assert.equal(withoutThinking('  <think>a</think>Salut'), 'Salut');
  assert.equal(withoutThinking('Salut'), 'Salut');
  assert.equal(withoutThinking('Salut <think>a</think> toi'), 'Salut <think>a</think> toi');
  assert.equal(withoutThinking('<think>jamais fermé'), '<think>jamais fermé');
  assert.equal(withoutThinking('<think>a</think>'), '');
});
