package com.riento.bije.kit.presentation

import com.riento.bije.kit.Make
import com.riento.bije.kit.store.DeliveryStatus
import com.riento.bije.kit.store.MessageRecord
import com.riento.bije.kit.store.MessageRow

/** A screen row (BijeKit `Make.row`); `seq` null is an unacknowledged send. Id "m<seq>" ("m0" when pending). */
fun row(seq: Long?, mine: Boolean = false, kind: String = "text"): MessageRow {
    val record = MessageRecord.of(Make.message("m${seq ?: 0}", "g", seq = seq ?: 0, author = if (mine) Make.ME else "tom"))
        .copy(seq = seq, kind = kind, status = if (seq == null) DeliveryStatus.PENDING else DeliveryStatus.SENT)
    return MessageRow(record, author = null, isMine = mine, reply = null, reactions = emptyList(), receipt = null, pendingImage = null)
}
