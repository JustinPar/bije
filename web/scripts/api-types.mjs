// The server's API as TypeScript types: `src/lib/api/schema.d.ts`, generated from `contract/openapi.json` (itself
// generated from the server's code). `npm run api:types` rewrites it; `src/lib/api/schema.test.ts` fails when it is
// out of date. A file (`format: binary`) is a `Blob`, what the browser uploads.

import { writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import openapiTS, { astToString } from 'openapi-typescript'
import ts from 'typescript'

const SPEC = new URL('../../contract/openapi.json', import.meta.url)
export const OUTPUT = fileURLToPath(new URL('../src/lib/api/schema.d.ts', import.meta.url))

const HEADER = `// Generated from contract/openapi.json by \`npm run api:types\` (scripts/api-types.mjs): do not edit by hand.\n\n`

const BLOB = ts.factory.createTypeReferenceNode('Blob')
const NULL = ts.factory.createLiteralTypeNode(ts.factory.createNull())

export async function generate() {
  // By its URL: the examples' `externalValue` (`fixtures/…`) resolve next to it.
  const ast = await openapiTS(SPEC, {
    transform(schema) {
      if (schema.format !== 'binary') return undefined
      const nullable = Array.isArray(schema.type) && schema.type.includes('null')
      return nullable ? ts.factory.createUnionTypeNode([BLOB, NULL]) : BLOB
    },
  })
  return HEADER + astToString(ast)
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(OUTPUT, await generate())
  console.log(`wrote ${OUTPUT}`)
}
