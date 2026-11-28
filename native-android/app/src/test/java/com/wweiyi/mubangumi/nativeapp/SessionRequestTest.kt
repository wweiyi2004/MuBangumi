package com.wweiyi.mubangumi.nativeapp

import kotlin.coroutines.Continuation
import kotlin.coroutines.suspendCoroutine
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertFalse
import org.junit.Test

class SessionRequestTest {
    @Test
    fun cancelledSessionDiscardsLateSuccessAndFailure() = runBlocking {
        for (response in listOf(Result.success("old account"), Result.failure(Exception("offline")))) {
            lateinit var pending: Continuation<String>
            var delivered = false
            val request = launch(start = CoroutineStart.UNDISPATCHED) {
                sessionRequest { suspendCoroutine<String> { pending = it } }
                    .onSuccess { delivered = true }
                    .onFailure { delivered = true }
            }
            request.cancel()
            pending.resumeWith(response)
            request.join()
            assertFalse(delivered)
        }
    }
}
