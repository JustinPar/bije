package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.AiMemoryBackfill
import com.riento.bije.kit.model.AiMemoryItem
import com.riento.bije.kit.model.AiMemoryResponse
import java.time.Duration
import java.time.Instant

/** Texts of the AI memory (spec « Clients »), the same on every client. */
object AiMemoryText {
    const val TITLE = "Mémoire de l'IA"
    const val HELP = "L'IA lit le groupe et retient ce qui compte. Tout le monde peut voir ce qu'elle retient et lui demander d'oublier."
    const val BACKFILL_QUESTION = "Lui faire lire l'historique ? (jusqu'aux 2 000 derniers messages)"
    const val READ_HISTORY = "Lire l'historique"
    const val START_NOW = "Partir de maintenant"
    const val DISABLE_MESSAGE = "L'IA oubliera tout ce qu'elle a appris sur ce groupe."
    const val DISABLE_CONFIRM = "Désactiver et oublier"
    const val CANCEL = "Annuler"
    const val ROW = "Ce que l'IA retient"
    const val PEOPLE = "Les gens"
    const val TOPICS = "Sujets en cours"
    const val DYNAMICS = "Ambiance du groupe"
    const val FOOTER = "Pour lui faire oublier quelque chose, écris « @ia oublie… »"
    const val EMPTY = "L'IA n'a encore rien retenu."

    /** Shown instead of [EMPTY] when the memory is switched off while its screen is open. */
    const val DISABLED = "La mémoire de l'IA est désactivée."

    /** « L'IA lit l'historique… 1 200 / 2 000 ». */
    fun backfill(progress: AiMemoryBackfill) = "L'IA lit l'historique… ${grouped(progress.done)} / ${grouped(progress.total)}"

    /** Thousands apart with a narrow no-break space (U+202F), as in French: 1 200. */
    fun grouped(n: Int): String {
        val digits = kotlin.math.abs(n).toString()
        val out = StringBuilder()
        digits.forEachIndexed { i, d ->
            if (i > 0 && (digits.length - i) % 3 == 0) out.append(' ')
            out.append(d)
        }
        return if (n < 0) "-$out" else out.toString()
    }

    /** How long ago a memory changed, in whole days elapsed (a date ahead counts 0). */
    fun age(at: Instant, now: Instant): String {
        val days = maxOf(0L, Duration.between(at, now).toDays())
        return when {
            days == 0L -> "aujourd'hui"
            days == 1L -> "hier"
            days < 7 -> "il y a $days jours"
            days < 30 -> if (days / 7 == 1L) "il y a 1 semaine" else "il y a ${days / 7} semaines"
            days < 365 -> "il y a ${days / 30} mois"
            else -> if (days / 365 == 1L) "il y a 1 an" else "il y a ${days / 365} ans"
        }
    }
}

/** « Les gens »: one group per person (subtitle = the name); the other sections: one group without subtitle. */
data class AiMemoryGroup(val id: String, val subtitle: String?, val items: List<AiMemoryItem>)

data class AiMemorySection(val title: String, val groups: List<AiMemoryGroup>)

object AiMemoryLayout {
    /** The sections to show, empty ones left out. `names`: user id to display name (unknown: « ? »). */
    fun sections(memory: AiMemoryResponse, names: Map<String, String>): List<AiMemorySection> = buildList {
        val people = memory.people.filter { it.items.isNotEmpty() }.map { AiMemoryGroup(it.userId, names[it.userId] ?: "?", it.items) }
        if (people.isNotEmpty()) add(AiMemorySection(AiMemoryText.PEOPLE, people))
        if (memory.topics.isNotEmpty()) add(AiMemorySection(AiMemoryText.TOPICS, listOf(AiMemoryGroup("topics", null, memory.topics))))
        if (memory.dynamics.isNotEmpty()) add(AiMemorySection(AiMemoryText.DYNAMICS, listOf(AiMemoryGroup("dynamics", null, memory.dynamics))))
    }
}
