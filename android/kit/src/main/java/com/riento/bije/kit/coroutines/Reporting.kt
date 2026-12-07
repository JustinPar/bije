package com.riento.bije.kit.coroutines

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.coroutines.cancellation.CancellationException

/**
 * [runCatching] for code that suspends (#288): a [CancellationException] is thrown again instead of
 * becoming a failure, so leaving a screen cancels its work quietly rather than showing an error.
 */
inline fun <T> suspendRunCatching(block: () -> T): Result<T> =
    try {
        Result.success(block())
    } catch (e: CancellationException) {
        throw e
    } catch (e: Throwable) {
        Result.failure(e)
    }

/**
 * Launches [block] and hands any failure to [onError] (a toast on screens), except a cancellation,
 * which only ends the coroutine (#288).
 */
fun CoroutineScope.launchReporting(
    onError: (Throwable) -> Unit,
    context: CoroutineContext = EmptyCoroutineContext,
    block: suspend CoroutineScope.() -> Unit,
): Job = launch(context) { suspendRunCatching { block() }.onFailure(onError) }

/**
 * Collects [this], running [action] for each value: a failure on one value goes to [onError] and the
 * next value is still handled, so one bad event never ends a long-lived loop (#288). A cancellation
 * still ends the collection.
 */
suspend fun <T> Flow<T>.collectReporting(onError: (Throwable) -> Unit, action: suspend (T) -> Unit) =
    collect { value -> suspendRunCatching { action(value) }.onFailure(onError) }
