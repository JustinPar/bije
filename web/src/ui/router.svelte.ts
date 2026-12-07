// The app's addresses: `/` (the list), `/c/{id}` (a conversation), `/b` (the Bijoux), `/b/{id}` (a Bijou, the link
// of the Agenda Bije), `/invite/{code}` (sign-up). The server answers every one of them with index.html (part 1,
// web.rs). The Bijoux are not on `/bijoux`, a route of the API: a navigation there would reach the API.

export type Route =
  | { name: 'home' }
  | { name: 'conversation'; id: string }
  | { name: 'bijoux' }
  | { name: 'bijou'; id: string }
  | { name: 'invite'; code: string }

export function parse(pathname: string): Route {
  const conversation = pathname.match(/^\/c\/([0-9a-f-]{36})\/?$/i)
  if (conversation) return { name: 'conversation', id: conversation[1].toLowerCase() }
  if (/^\/b\/?$/.test(pathname)) return { name: 'bijoux' }
  const bijou = pathname.match(/^\/b\/([0-9a-f-]{36})\/?$/i)
  if (bijou) return { name: 'bijou', id: bijou[1].toLowerCase() }
  const invite = pathname.match(/^\/invite\/([^/]+)\/?$/)
  if (invite) return { name: 'invite', code: decoded(invite[1]) }
  return { name: 'home' }
}

/**
 * A badly encoded link (`/invite/%E0`) is kept as typed: the sign-up opens and the server refuses the code, where a
 * throw here, at the module's start, left a blank page (#311).
 */
function decoded(segment: string): string {
  try {
    return decodeURIComponent(segment)
  } catch {
    return segment
  }
}

class Router {
  route: Route = $state(parse(location.pathname))

  constructor() {
    addEventListener('popstate', () => (this.route = parse(location.pathname)))
  }

  go(path: string, replace = false): void {
    if (replace) history.replaceState(null, '', path)
    else if (location.pathname !== path) history.pushState(null, '', path)
    this.route = parse(path)
  }
}

export const router = new Router()
