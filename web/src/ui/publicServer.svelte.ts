// The server's name and logo before signing in (spec 2026-12-27): the sign-in, sign-up and « Ce serveur est neuf »
// screens show them. Read once from `GET /server/info` (public) by the app; signed in, the session keeps its own copy.

import type { Api } from '../lib/api/client'
import type { ServerInfo } from '../lib/api/types'
import { readServerInfo } from '../lib/logic/serverInfo'

export const publicServer: { info: ServerInfo | null } = $state({ info: null })

export async function loadPublicServer(api: Api): Promise<void> {
  publicServer.info = (await readServerInfo(() => api.serverInfo(), location.origin)) ?? publicServer.info
}
