// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import com.ari1008.tribune.photos.MapView
import com.ari1008.tribune.photos.MapRules
import com.ari1008.tribune.photos.MapPoint
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.Device
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.Photo
import com.ari1008.tribune.data.PhotoDays
import com.ari1008.tribune.data.PhotoDetails
import com.ari1008.tribune.data.PhotoKind
import com.ari1008.tribune.data.PhotoQuery
import com.ari1008.tribune.data.PhotoSort
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.photos.nextSlide
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class PhotosTest {
    private val web = MockWebServer()
    private val device = Device("d1", "TV")
    private val asked = java.util.Collections.synchronizedList(mutableListOf<RecordedRequest>())
    private val answers = java.util.concurrent.ConcurrentHashMap<String, String>()

    @Before fun start() {
        web.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                asked += request
                return answers[request.url.encodedPath]?.let { MockResponse(body = it) } ?: MockResponse(code = 404)
            }
        }
        web.start()
        answers["/identity"] = """{"MediaContainer":{"machineIdentifier":"m1"}}"""
    }
    @After fun stop() = web.close()
    private val address get() = "http://${web.hostName}:${web.port}"
    private fun emby(kind: ServerKind = ServerKind.EMBY) = EmbyServer(Account(address, "s", "Salon", "u1", "ana", "secret", kind), device, OkHttpClient()).photos
    private val route = PlexRoute()
    private val plex get() = PlexServer(Account(address, "m1", "Salon", "u1", "ana", "secret", ServerKind.PLEX), device, OkHttpClient.Builder().addInterceptor(route).build(), route).photos

    @Test fun `a photo keeps the day the camera wrote`() {
        answers["/Users/u1/Items"] = """{"Items":[{"Id":"p","Name":"IMG","Type":"Photo","PremiereDate":"2024-07-14T23:50:00.0000000Z","DateCreated":"2024-07-14T23:50:00.0000000Z","ImageTags":{"Primary":"t"},"Width":4000,"Height":3000,"Path":"C:\\a\\b.jpg"},{"Id":"c","Name":"MOV","Type":"Video","ImageTags":{"Primary":"t"}},{"Id":"x","Type":"Movie"}],"TotalRecordCount":3}"""
        val photos = runBlocking { emby().photos("L", null, PhotoQuery(), 0) }.items
        assertEquals(LocalDate.of(2024, 7, 14), photos[0].day)
        assertEquals(LocalDateTime.of(2024, 7, 14, 23, 50), photos[0].details.takenAt)
        assertEquals("4000 × 3000" to "b.jpg", photos[0].details.size to photos[0].details.file)
        assertEquals(listOf(PhotoKind.PHOTO, PhotoKind.CLIP), photos.map { it.kind })
        assertNull("Emby has no picture of a clip", photos[1].thumb)
    }
    @Test fun `favourites are looked for in every folder, and one folder alone otherwise`() {
        answers["/Users/u1/Items"] = """{"Items":[]}"""
        runBlocking { emby().photos("L", "f", PhotoQuery(sort = PhotoSort.NAME, ascending = true), 0) }
        asked.last().url.run { assertEquals("false", queryParameter("Recursive")); assertEquals("f", queryParameter("ParentId")); assertEquals("Ascending", queryParameter("SortOrder")) }
        runBlocking { emby().photos("L", "f", PhotoQuery(favorites = true, from = "2024-01-01", to = "2024-12-31"), 0) }
        asked.last().url.run { assertEquals("true", queryParameter("Recursive")); assertEquals("IsFavorite", queryParameter("Filters")); assertEquals("2024-12-31T23:59:59Z", queryParameter("MaxPremiereDate")) }
    }
    @Test fun `a library of home videos is one of photos when it has some`() {
        answers["/Users/u1/Views"] = """{"Items":[{"Id":"1","Name":"Famille","CollectionType":"homevideos"},{"Id":"2","Name":"Films","CollectionType":"movies"}]}"""
        answers["/Users/u1/Items"] = """{"Items":[],"TotalRecordCount":4}"""
        assertEquals(listOf("1"), runBlocking { emby().libraries() }.map { it.id })
        answers["/Users/u1/Items"] = """{"Items":[],"TotalRecordCount":0}"""
        assertTrue(runBlocking { emby().libraries() }.isEmpty())
    }

    @Test fun `Plex tells its folders from its photos, and the camera on the photo itself`() {
        val item = """{"ratingKey":"7","key":"/library/metadata/7","type":"photo","title":"IMG","originallyAvailableAt":"2024-07-14","userRating":10,"thumb":"/t","Media":[{"width":4032,"height":3024,"make":"Google","model":"Pixel 8","aperture":"f/1.7","exposure":"1/125","iso":64,"Part":[{"key":"/library/parts/5/file.jpg","file":"/a/b.jpg"}]}]}"""
        answers["/library/sections/L/all"] = """{"MediaContainer":{"totalSize":9,"Metadata":[$item,{"ratingKey":"8","key":"/library/metadata/8/children","type":"photo","title":"Vacances"}]}}"""
        answers["/library/metadata/7"] = """{"MediaContainer":{"Metadata":[$item]}}"""
        val page = runBlocking { plex.photos("L", null, PhotoQuery(from = "2024-01-01", to = "2024-12-31"), 0) }
        assertEquals("7", page.items.single().id)
        assertTrue(page.items.single().favorite && page.items.single().full!!.address.endsWith("/library/parts/5/file.jpg"))
        asked.last().url.run { assertEquals("2025-01-01", queryParameter("originallyAvailableAt<")); assertEquals("originallyAvailableAt:desc", queryParameter("sort")) }
        assertEquals("Vacances", runBlocking { plex.folders("L", null) }.single().name)
        val details = runBlocking { plex.details(page.items.single()) }
        assertEquals("Google Pixel 8" to "f/1.7 · 1/125 s · ISO 64", details.camera to details.settings)
    }

    @Test fun `a make is not said twice`() {
        assertEquals("Canon EOS R6", PhotoDetails(make = "Canon", model = "Canon EOS R6").camera)
        assertEquals("f/2 · 2 s", PhotoDetails(fNumber = 2.0, exposure = 2.0).settings)
        assertNull(PhotoDetails().settings)
        assertEquals(2.8, PhotoDays.fNumber(3.0), 0.0)
    }
    @Test fun `this day in other years`() {
        val days = PhotoDays.onThisDay(LocalDate.of(2028, 2, 29), listOf(2024, 2023, 2028, 2020, 2024))
        assertEquals(listOf("2024-02-29", "2020-02-29"), days.map { "$it" })
        val years = listOf(2021, 2022, 2026)
        val today = LocalDate.of(2026, 12, 25)
        assertTrue(PhotoDays.year(today, years) != PhotoDays.year(today.plusDays(1), years))
        assertNull(PhotoDays.year(today, listOf(2026)))
        assertNull(PhotoDays.written("0001-01-01T00:00:00.0000000Z"))
        assertEquals(LocalDateTime.of(2026, 1, 1, 0, 30), PhotoDays.moment("2025-12-31T23:30:00.0000000Z", ZoneId.of("Europe/Paris")))
    }
    @Test fun `a slideshow passes over the clips and starts again`() {
        val photos = "pcpc".mapIndexed { i, c -> Photo("$i", "", if (c == 'p') PhotoKind.PHOTO else PhotoKind.CLIP) }
        assertEquals(2, nextSlide(photos, 0))
        assertEquals(0, nextSlide(photos, 2))
        assertNull(nextSlide(photos.take(2), 0))
        assertNull(nextSlide(emptyList(), 0))
    }

    private fun placed(id: String, latitude: Double?, longitude: Double?, day: Int = 1) =
        Photo(id, id, PhotoKind.PHOTO, java.time.LocalDate.of(2024, 5, day), details = PhotoDetails(latitude = latitude, longitude = longitude))

    @Test fun aPlaceIsPutWhereTheMapDrawsIt() {
        // Marseille is in the tile 8/131/93.
        val at = MapRules.point(43.2965, 5.3698)
        assertEquals(131, (at.x * 256).toInt()); assertEquals(93, (at.y * 256).toInt())
        assertEquals(null, MapRules.point(placed("a", 0.0, 0.0))); assertEquals(null, MapRules.point(placed("a", 43.0, null)))
    }

    @Test fun photosOfOnePlaceAreShownAsOne() {
        val all = listOf(placed("old", 43.2965, 5.3698, 1), placed("new", 43.2966, 5.3699, 9), placed("paris", 48.85, 2.35), placed("nowhere", null, null))
        val far = MapRules.spots(all, 64.0)
        assertEquals(listOf(listOf("new", "old"), listOf("paris")), far.map { spot -> spot.photos.map { it.id } }.sortedByDescending { it.size })
        for (spot in far) assertEquals(spot.photos.size, all.count { photo -> MapRules.point(photo)?.let { it in spot.cell } == true })
        assertEquals(3, MapRules.spots(all, 4_000_000.0).size)
    }

    @Test fun theMapOpensOnEveryPhoto() {
        val points = listOf(MapRules.point(43.3, 5.4), MapRules.point(48.85, 2.35))
        val view = MapRules.around(points, 1000.0, 2000.0, 256.0)
        val world = 256 * Math.pow(2.0, view.zoom)
        for (point in points) { assertTrue(Math.abs(point.x - view.center.x) * world <= 500); assertTrue(Math.abs(point.y - view.center.y) * world <= 1000) }
        assertEquals(14.0, MapRules.around(points.take(1), 1000.0, 2000.0, 256.0).zoom, 0.0)
    }

    @Test fun whatIsUnderTheFingersStaysThereWhileZooming() {
        val view = MapView(MapPoint(0.5, 0.4), 4.0)
        fun under(v: MapView) = v.center.x + 200 / (256 * Math.pow(2.0, v.zoom))
        assertEquals(under(view), under(view.zoomed(1.5, 256.0, 200.0, 0.0)), 1e-9)
        assertEquals(MapView.MAX_ZOOM, view.zoomed(40.0, 256.0).zoom, 0.0)
    }
}
