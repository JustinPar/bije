package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.ReminderDto
import com.riento.bije.kit.model.SlashCommand
import com.riento.bije.kit.net.ApiError
import java.time.Instant
import java.time.ZoneId

/** The texts of the reminders (#285): the confirmation, the refusals, and « Mes rappels ». */
object Reminders {
    /** After `POST …/reminders`: « ⏰ Rappel programmé pour le 27 octobre à 8 h 00 », at the device's time. */
    fun scheduled(dueAt: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String =
        "⏰ Rappel programmé pour le " + MessageText.remindDate(dueAt, now, zone)

    /** A row of « Mes rappels »: « le 27 octobre à 8 h 00 ». */
    fun due(dueAt: Instant, now: Instant = Instant.now(), zone: ZoneId = ZoneId.systemDefault()): String =
        "le " + MessageText.remindDate(dueAt, now, zone)

    /** Who a reminder is for, under its row. */
    fun kindLabel(kind: String): String = when (kind) {
        ReminderDto.PERSONAL -> "Pour toi seul"
        ReminderDto.QUOTED -> "Message cité"
        else -> "Pour la conversation"
    }

    /** « Mes rappels » with nothing pending. */
    const val EMPTY = "Aucun rappel en attente."

    /** No network: reminders are never queued. */
    const val OFFLINE = "Rappel impossible hors ligne."

    /** Another error answer (5xx, 403…). */
    const val FAILED = "Le rappel n’a pas pu être programmé."

    /**
     * Why `POST …/reminders` failed, the text staying in the field: 50 pending, a bad usage (« Commande incomplète :
     * /rappel <quand> <texte> », the usage from `GET /commands`), offline.
     */
    fun refusal(error: Throwable, name: String, commands: List<SlashCommand>): String {
        val http = error as? ApiError.Http ?: return if (error is ApiError.Transport) OFFLINE else FAILED
        if (http.status != 400) return FAILED
        if (http.serverMessage == SlashCommands.TOO_MANY_REMINDERS_SERVER) return SlashCommands.TOO_MANY_REMINDERS
        val command = commands.firstOrNull { it.name == name } ?: SlashCommand(name)
        return SlashCommands.usageError(command)
    }
}
