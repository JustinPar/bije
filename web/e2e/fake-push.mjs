// A stand-in for a browser's push service in the end-to-end tests (#70), on 127.0.0.1:<port>:
//   POST /push/<id>     -> 201, keeps the request (headers and encrypted body)
//   GET  /received/<id> -> what came for <id>: [{ headers, body (base64) }]
// The test decrypts the bodies itself (web/e2e/webpush.ts), with Node's crypto.
import { createServer } from 'node:http'

const port = Number(process.argv[2] ?? 8396)
const received = new Map()

createServer((request, response) => {
  const url = new URL(request.url, `http://127.0.0.1:${port}`)
  const chunks = []
  request.on('data', (chunk) => chunks.push(chunk))
  request.on('end', () => {
    const push = url.pathname.match(/^\/push\/([^/]+)$/)
    if (request.method === 'POST' && push) {
      const list = received.get(push[1]) ?? []
      list.push({ headers: request.headers, body: Buffer.concat(chunks).toString('base64') })
      received.set(push[1], list)
      response.writeHead(201)
      return response.end()
    }
    const asked = url.pathname.match(/^\/received\/([^/]+)$/)
    if (request.method === 'GET' && asked) {
      response.writeHead(200, { 'Content-Type': 'application/json' })
      return response.end(JSON.stringify(received.get(asked[1]) ?? []))
    }
    response.writeHead(404)
    response.end()
  })
}).listen(port, '127.0.0.1')
