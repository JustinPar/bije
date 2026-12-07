package com.riento.bije.kit.session

import android.content.Context
import android.content.SharedPreferences

/**
 * « Afficher les styles des autres » used to stay on the phone (before #32). After the first answer of
 * `GET /settings`, the local value is forgotten, never sent: since the server's reset of 2026-10-20,
 * what it holds was chosen on some device and must win. A server without settings (404) never
 * answers, so the value stays until then.
 */
object LegacySettings {
    /** Where the app kept it: its SharedPreferences file and key. */
    const val PREFS_NAME = "bije.prefs"
    const val SHOW_OTHERS_KEY = "showOthersMessageStyles"
}

/** The old local value: the app's preferences, a fake in tests. */
interface LegacySettingsSource {
    /** null when there is none. */
    fun showOthersStyles(): Boolean?
    fun forget()
}

class SharedPreferencesLegacySettings(private val prefs: SharedPreferences) : LegacySettingsSource {
    constructor(context: Context) : this(context.getSharedPreferences(LegacySettings.PREFS_NAME, Context.MODE_PRIVATE))

    override fun showOthersStyles(): Boolean? =
        if (prefs.contains(LegacySettings.SHOW_OTHERS_KEY)) prefs.getBoolean(LegacySettings.SHOW_OTHERS_KEY, true) else null

    override fun forget() = prefs.edit().remove(LegacySettings.SHOW_OTHERS_KEY).apply()
}
