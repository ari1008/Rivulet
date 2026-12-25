// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.catalog

import com.ari1008.tribune.services.ServiceJson
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.Ids
import java.io.BufferedReader
import java.io.File
import java.io.OutputStream
import java.security.MessageDigest
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream
import kotlinx.serialization.Serializable

/** Everything read of a server's libraries so far. */
class CatalogSnapshot(val libraries: List<Shelf> = emptyList()) {
    class Shelf(
        val id: String, val fetchedAt: Long,
        /** Where the reading goes on; null once it is whole. */
        val next: Int?, val total: Int, val entries: List<CatalogEntry>,
    ) { val isWhole get() = next == null }
    val entries: List<CatalogEntry> get() = libraries.flatMap { it.entries }
}

/** Written beside, then put in place: closing the app in the middle leaves the old one. */
internal fun writeWhole(file: File, write: (OutputStream) -> Unit) {
    file.parentFile?.mkdirs()
    val fresh = File(file.path + ".new")
    fresh.outputStream().buffered().use(write)
    if (!fresh.renameTo(file)) { file.delete(); fresh.renameTo(file) }
}

/**
 * The libraries on disk, one file for each server and account, a title a line: a large one is never held twice in memory.
 * People are written once, and named by their place after that.
 */
class CatalogFiles(private val folder: File, private val now: () -> Long = System::currentTimeMillis) {
    @Serializable private class Line(
        val shelf: ShelfLine? = null, val person: CreditedPerson? = null,
        val title: Title? = null, val credits: List<Int> = emptyList(), val studios: List<String> = emptyList(), val countries: List<String> = emptyList(), val ids: Ids = Ids.NONE,
    )
    @Serializable private class ShelfLine(val id: String, val fetchedAt: Long, val next: Int? = null, val total: Int)

    /** The name says nothing of the server nor of who is on it. */
    private fun file(owner: String) = folder.resolve(MessageDigest.getInstance("SHA-256").digest(owner.toByteArray()).take(12).joinToString("") { "%02x".format(it) } + ".v1.gz")

    fun save(snapshot: CatalogSnapshot, owner: String) = writeWhole(file(owner)) { out ->
        GZIPOutputStream(out).bufferedWriter().use { writer ->
            fun line(line: Line) { writer.write(ServiceJson.encodeToString(line)); writer.write("\n") }
            val people = HashMap<CreditedPerson, Int>()
            for (shelf in snapshot.libraries) {
                line(Line(ShelfLine(shelf.id, shelf.fetchedAt, shelf.next, shelf.total)))
                for (entry in shelf.entries) {
                    val credits = entry.credits.map { (person, job) -> people.getOrPut(person) { line(Line(person = person)); people.size } * JOBS + job.ordinal }
                    line(Line(title = entry.title, credits = credits, studios = entry.studios, countries = entry.countries, ids = entry.ids))
                }
            }
            line(Line())
        }
    }

    /** Null when there is none, or when it was cut short. */
    fun load(owner: String): CatalogSnapshot? = runCatching {
        file(owner).apply { setLastModified(now()) }.inputStream().use { input -> read(GZIPInputStream(input.buffered()).bufferedReader()) }
    }.getOrNull()

    private fun read(reader: BufferedReader): CatalogSnapshot? {
        val shelves = ArrayList<CatalogSnapshot.Shelf>()
        val people = ArrayList<CreditedPerson>()
        val pool = CreditPool()
        var entries = ArrayList<CatalogEntry>()
        while (true) {
            val line = ServiceJson.decodeFromString<Line>(reader.readLine() ?: return null)
            when {
                line.shelf != null -> { entries = ArrayList(); shelves += CatalogSnapshot.Shelf(line.shelf.id, line.shelf.fetchedAt, line.shelf.next, line.shelf.total, entries) }
                line.person != null -> people += line.person
                line.title != null -> entries += pool.share(CatalogEntry(line.title, line.credits.map { Credit(people[it / JOBS], CreditJob.entries[it % JOBS]) }, line.studios, line.countries, line.ids))
                else -> return CatalogSnapshot(shelves)
            }
        }
    }

    /** A server not opened for a month is let go. */
    fun removeOld() { folder.listFiles()?.filter { now() - it.lastModified() > MONTH }?.forEach { it.delete() } }
    fun remove(owner: String) { file(owner).delete() }

    private companion object {
        val JOBS = CreditJob.entries.size
        const val MONTH = 30 * 24 * 3_600_000L
    }
}
