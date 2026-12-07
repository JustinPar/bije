// A stand-in for Klipy's API in the end-to-end tests (#13), on 127.0.0.1:<port>, in Klipy's answer format
// (same as server/tests/common/klipy.rs):
//   GET  /api/v1/<key>/gifs/trending       -> two GIFs
//   GET  /api/v1/<key>/gifs/search?q=chat  -> one GIF ; q=rien -> none ; q=panne -> 429 (quota)
//   GET  /api/v1/<key>/gifs/items?slugs=... -> those GIFs
//   POST /api/v1/<key>/gifs/share/<slug>   -> ok
//   GET  /files/<anything>.webp            -> a 4 x 4 animated WebP of 2 frames
// The server does not follow redirects for Klipy files, so the files are served directly.
import { createServer } from 'node:http'

const port = Number(process.argv[2] ?? 8397)
const base = `http://127.0.0.1:${port}`
const webp = Buffer.from('UklGRoQAAABXRUJQVlA4WAoAAAACAAAAHwAAFwAAQU5JTQYAAAD/////AABBTk1GKAAAAAAAAAAAAB8AABcAAGQAAAJWUDhMDwAAAC8fwAUABxD9j/4HIqL/AQBBTk1GKAAAAAAAAAAAAB8AABcAAGQAAABWUDhMDwAAAC8fwAUABxDR//4HIqL/AQA=', 'base64')
const gifs = {
  'chat-qui-danse-7Hx2': 'Chat qui danse',
  'bravo-applaudissements-k3Lm': 'Bravo',
}

function variant(slug, size, width, height) {
  return { webp: { url: `${base}/files/${slug}-${size}.webp`, width, height, size: webp.length } }
}

function item(slug, index) {
  return {
    id: 1000 + index, slug, title: gifs[slug], type: 'gif',
    file: { md: variant(slug, 'md', 360, 240), sm: variant(slug, 'sm', 180, 120), xs: variant(slug, 'xs', 90, 60) },
  }
}

function list(slugs, page) {
  return { result: true, data: { data: slugs.map(item), current_page: page, per_page: 24, has_next: false } }
}

createServer((request, response) => {
  const url = new URL(request.url, base)
  const json = (status, body) => {
    response.writeHead(status, { 'Content-Type': 'application/json' })
    response.end(JSON.stringify(body))
  }
  request.resume()
  request.on('end', () => {
    const page = Number(url.searchParams.get('page') ?? 1)
    if (url.pathname.startsWith('/files/')) {
      response.writeHead(200, { 'Content-Type': 'image/webp', 'Content-Length': webp.length })
      return response.end(webp)
    }
    if (url.pathname.endsWith('/gifs/trending')) return json(200, list(Object.keys(gifs), page))
    if (url.pathname.endsWith('/gifs/search')) {
      const q = url.searchParams.get('q') ?? ''
      if (q === 'panne') return json(429, { result: false, message: 'Too many requests' })
      return json(200, list(q === 'rien' ? [] : ['chat-qui-danse-7Hx2'], page))
    }
    if (url.pathname.endsWith('/gifs/items')) {
      const slugs = (url.searchParams.get('slugs') ?? '').split(',').filter((s) => s in gifs)
      return json(200, list(slugs, 1))
    }
    if (url.pathname.includes('/gifs/share/')) return json(200, { result: true })
    json(404, { result: false })
  })
}).listen(port, '127.0.0.1')
