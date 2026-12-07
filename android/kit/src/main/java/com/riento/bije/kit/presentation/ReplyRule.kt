package com.riento.bije.kit.presentation

import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow

/**
 * Replies point at a server message: only acknowledged rows (a seq, not a `local:` id) that
 * are neither deleted nor system lines. Pending and failed sends offer no « Répondre ».
 */
val MessageRow.acceptsReplies: Boolean
    get() = message.status == DeliveryStatus.SENT && message.seq != null && message.kind != "system" &&
        !message.id.startsWith(MessageRecord.localId("")) && !message.isDeleted
