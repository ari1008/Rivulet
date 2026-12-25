// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.content.Context
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import java.io.File

/** On a test device, a file named "fake-services" sends what is asked of outside services to the address it holds. */
fun OkHttpClient.Builder.testServices(context: Context) = addInterceptor { chain ->
    val fake = File(context.filesDir, "fake-services").takeIf { it.exists() }?.readText()?.trim() ?: return@addInterceptor chain.proceed(chain.request())
    val url = chain.request().url
    chain.proceed(chain.request().newBuilder().url("$fake/${url.host}${url.encodedPath}${url.encodedQuery?.let { "?$it" }.orEmpty()}".toHttpUrl()).build())
}
