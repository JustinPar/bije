// A stand-in for whisper-server in the end-to-end tests (#14): every POST gets the same transcript,
// in the shape of whisper.cpp's `/inference` answer; any GET (the health check) gets 200.
import { createServer } from 'node:http'

const port = Number(process.argv[2] ?? 8398)
createServer((request, response) => {
  request.resume()
  request.on('end', () => {
    response.writeHead(200, { 'Content-Type': 'application/json' })
    response.end(JSON.stringify({ text: ' Bonjour depuis le faux Whisper.' }))
  })
}).listen(port, '127.0.0.1')
