// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.people

import androidx.compose.runtime.Composable
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.live.Subscription

/** The people at home, and who is here, for what is being drawn. */
@Composable
fun peopleHere(app: TribuneApp): People = app.people.state.collectAsStateWithLifecycle().value

/** The subscription the person here watches. */
@Composable
fun subscriptionHere(app: TribuneApp): Subscription = app.subscription.collectAsStateWithLifecycle().value
