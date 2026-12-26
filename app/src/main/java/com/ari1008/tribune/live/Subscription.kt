// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import com.ari1008.tribune.films.IptvFilms
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.sport.SportsHub

/** A live TV subscription and all that is read from it. [who] added it for themselves; null for the home's. */
class Subscription(val who: String?, val live: LiveTv, val films: IptvFilms, val broadcasts: BroadcastGuide, val hub: SportsHub) {
    val isHome get() = who == null
    /** Its person was deleted. */
    fun discard() { if (!isHome) live.disconnect() }
}
