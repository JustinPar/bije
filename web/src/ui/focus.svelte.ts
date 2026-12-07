// A conversation opened on one message (#50): a click on a notification asks for it, the
// conversation's screen takes the request once, then centres and flashes the message like a quote.

export interface FocusRequest {
  conversationId: string
  messageId: string
  /** Known for a search result (#31): the walk back through the history stops once past it. */
  seq: number | null
}

export class MessageFocus {
  request: FocusRequest | null = $state(null)

  /** Any opening sets it: an opening without a message drops an older request. */
  set(conversationId: string, messageId: string | null, seq: number | null = null): void {
    this.request = messageId ? { conversationId, messageId, seq } : null
  }

  /** The message to show in this conversation, handed out once. */
  take(conversationId: string): string | null {
    return this.takeRequest(conversationId)?.messageId ?? null
  }

  /** The same, with its seq when known. */
  takeRequest(conversationId: string): FocusRequest | null {
    const request = this.request
    if (request?.conversationId !== conversationId) return null
    this.request = null
    return request
  }
}

export const messageFocus = new MessageFocus()
