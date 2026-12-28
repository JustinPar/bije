package com.riento.bije

import android.app.Application
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner

class BijeApplication : Application() {
    lateinit var services: AppServices
        private set

    override fun onCreate() {
        super.onCreate()
        services = AppServices(this)
        coil3.SingletonImageLoader.setSafe { services.imageLoader }
        // The socket is open only while the app is on screen (the server then pushes nothing to it).
        // A process started for a push has no screen: its restored session starts with the socket
        // closed, else the server would take this device for active and stop pushing to it.
        val lifecycle = ProcessLifecycleOwner.get().lifecycle
        services.accounts.appIsActive = lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)
        lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                services.accounts.appIsActive = true
                services.calendar.wake()
            }
            override fun onStop(owner: LifecycleOwner) {
                services.accounts.appIsActive = false
                services.offerConversations()
            }
        })
        services.accounts.restore()
    }
}
