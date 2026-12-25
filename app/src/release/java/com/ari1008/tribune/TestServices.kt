// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.content.Context
import com.ari1008.tribune.cast.CastDevice
import okhttp3.OkHttpClient

@Suppress("UnusedReceiverParameter")
fun OkHttpClient.Builder.testServices(@Suppress("UNUSED_PARAMETER") context: Context) = this

fun testCastDevices(@Suppress("UNUSED_PARAMETER") context: Context): List<CastDevice> = emptyList()
