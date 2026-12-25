// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.live

import java.security.MessageDigest
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** A guide read on top of the provider's, added by hand or one of [FreeGuides]. Its address can hold a password: it is kept encrypted, and only [key] goes elsewhere. */
@Serializable
data class BackupGuide(val name: String, val address: String, /** The only country whose channels it serves. */ val country: String? = null) {
    val key: String get() = MessageDigest.getInstance("SHA-256").digest(address.toByteArray()).take(8).joinToString("") { "%02x".format(it) }

    companion object {
        /** Null for what leads nowhere. Named after its site when no name was typed. */
        fun of(name: String, typed: String): BackupGuide? {
            val address = typed.trim().let { if ("://" in it) it else "http://$it" }
            val url = address.toHttpUrlOrNull()?.takeIf { typed.isNotBlank() } ?: return null
            return BackupGuide(name.trim().ifEmpty { url.host }, address)
        }
    }
}

/**
 * Public guides, read without anyone looking for an address. Each serves the channels of one country only: "beIN Sports 1"
 * is not the same station in France and in Turkey.
 */
object FreeGuides {
    private fun share(file: String, country: String) = BackupGuide("EPGShare $file", "https://epgshare01.online/epgshare01/epg_ripper_$file.xml.gz", country)

    /** Read as soon as the subscription has channels of theirs. By country, the fullest first. */
    private val everyday = listOf(
        BackupGuide("XMLTV France", "https://xmltvfr.fr/xmltv/xmltv_fr.xml.gz", "fr"),
        share("FR1", "fr"), share("UK1", "gb"), share("US2", "us"), share("US_SPORTS1", "us"), share("ES1", "es"), share("PT1", "pt"),
    )
    /** The rest of the world, over 100 MB together: read once the person looks at a channel of the country. */
    private val world = (
        "BE2 CH1 LU1 DE1 AT1 IT1 NL1 IE1 MT1 DK1 SE1 NO1 FI1 LT1 LV1 PL1 CZ1 SK1 HU1 RO1 RO2 BG1 GR1 CY1 AL1 BA1 HR1 RS1 UA1 TR3 TR1 " +
            "CA2 MX1 BR1 BR2 AR1 CL1 CO1 PE1 UY1 EC1 CR1 PA1 DO1 SV1 JM1 ZA1 KE1 NG1 AE1 SA2 IL1 IN1 IN4 JP1 JP2 KR1 HK1 SG1 MY1 PH2 ID1 VN1 AU1 NZ1"
        ).split(' ').map { share(it, it.take(2).lowercase()) }

    val worldCountries: Set<String> = world.mapNotNullTo(HashSet()) { it.country }

    /** Those of the subscription's own countries, and of those [lookedAt]. */
    fun of(present: Set<String>, lookedAt: List<String>): List<BackupGuide> = everyday.filter { it.country in present } + world.filter { it.country in lookedAt && it.country in present }
}
