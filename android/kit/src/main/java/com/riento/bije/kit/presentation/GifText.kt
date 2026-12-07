package com.riento.bije.kit.presentation

import com.riento.bije.kit.model.GifItem

/** The French texts of GIFs (#13), the same on every client. */
object GifText {
    const val MENU_ITEM = "GIF"
    const val BADGE = "GIF"
    const val PREVIEW = "GIF"
    /** Klipy's attribution rules: the field names KLIPY, in capitals. */
    const val SEARCH_PLACEHOLDER = "Rechercher sur KLIPY"
    /** Accessibility label of the « Powered by KLIPY » logo. */
    const val ATTRIBUTION = "Propulsé par KLIPY"
    const val UNAVAILABLE = "Recherche de GIF indisponible pour le moment"
    const val NO_RESULTS = "Aucun GIF trouvé"
    const val TOO_LARGE = "Ce GIF est trop lourd (15 Mo au plus)"
    const val TOO_WIDE = "Ce GIF est trop grand (1\u202F024 px de côté au plus)"
    const val BUBBLE_LABEL = "GIF, toucher pour agrandir"

    /** TalkBack label of a grid cell: the GIF's title, « GIF » when it has none. */
    fun cellLabel(item: GifItem): String = item.title.trim().ifEmpty { BADGE }
}
