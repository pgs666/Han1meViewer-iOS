package com.yenaly.han1meviewer.shared.repository

import com.yenaly.han1meviewer.shared.home.HomeFeature
import com.yenaly.han1meviewer.shared.model.HanimeItemType
import com.yenaly.han1meviewer.shared.model.HomePage
import com.yenaly.han1meviewer.shared.model.SearchParams
import com.yenaly.han1meviewer.shared.network.testHttpClient
import com.yenaly.han1meviewer.shared.parser.KsoupHtmlParser
import com.yenaly.han1meviewer.shared.session.MemorySessionStore
import com.yenaly.han1meviewer.shared.test.runTest
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.http.HttpStatusCode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class KtorSearchRepositoryTest {
    @Test
    fun trailerSectionUsesTheSameSearchCategoryAsTheResultsPage() = runTest {
        val html = """
            <div class="content-padding-new"><p>Search filters</p></div>
            <div class="home-rows-videos-wrapper">
              <a href="/watch?v=7777">
                <div class="video-card-inner">
                  <div class="hidden-xs">11月27日</div>
                  <img src="/trailer.jpg">
                  <div class="home-rows-videos-title">Trailer A</div>
                </div>
              </a>
              <a href="/watch?v=7777"><img src="/trailer.jpg"><div class="home-rows-videos-title">Trailer A</div></a>
            </div>
            <ul class="pagination"><li><a class="page-link" href="/search?page=2">2</a></li></ul>
        """.trimIndent()
        val requestedPages = mutableListOf<String>()
        val engine = MockEngine { request ->
            assertEquals("/mirror/search", request.url.encodedPath)
            assertEquals("新番預告", request.url.parameters["genre"])
            assertEquals(null, request.url.parameters["query"])
            assertEquals(null, request.url.parameters["sort"])
            requestedPages += checkNotNull(request.url.parameters["page"])
            respond(html, HttpStatusCode.OK)
        }
        val repository = KtorSearchRepository(
            sessionStore = MemorySessionStore(),
            baseUrl = "https://mirror.example/mirror",
            client = testHttpClient(engine),
        )
        val homeRepository = object : HomeRepository {
            override suspend fun getHomePage(requireSession: Boolean) = HomePage(null, null, null, null, emptyList(), null)
        }

        val feature = HomeFeature(homeRepository, searchRepository = repository)
        val section = assertNotNull(withContext(Dispatchers.Default) {
            feature.loadTrailers()
        })
        assertEquals("newAnimeTrailer", section.key)
        assertEquals(1, section.videoCount())
        assertEquals("7777", section.videoAt(0)?.videoCode)
        assertEquals("11月27日", section.videoAt(0)?.uploadTime)

        val result = repository.search(SearchParams(keyword = "", genre = "新番預告"), page = 1)
        assertTrue(result.hasNext)
        assertEquals(HanimeItemType.Simplified, result.items.first().itemType)
        assertEquals(listOf("1", "1"), requestedPages)
    }

    @Test
    fun subscribedArtistUsesSubscriptionEndpointAndQuery() = runTest {
        var requestedPath = ""
        var requestedQuery: String? = null
        val html = """
            <html><body>
              <div class="subscriptions-nav"></div>
              <div class="content-padding-new">
                <div class="video-item-container" title="[Eros] Complete">
                  <a class="video-link" href="/watch?v=98758"></a>
                  <img class="main-thumb" src="/cover.jpg">
                  <div class="subtitle"><a>Eros • 4年前</a></div>
                </div>
              </div>
            </body></html>
        """.trimIndent()
        val engine = MockEngine { request ->
            requestedPath = request.url.encodedPath
            requestedQuery = request.url.parameters["query"]
            respond(html, HttpStatusCode.OK)
        }
        val repository = KtorSearchRepository(
            sessionStore = MemorySessionStore(),
            baseUrl = "https://mirror.example/custom",
            client = testHttpClient(engine),
            parser = KsoupHtmlParser("https://mirror.example/custom"),
        )

        val result = repository.searchSubscribedArtist("Eros", page = 1)

        assertEquals("/custom/subscriptions", requestedPath)
        assertEquals("Eros", requestedQuery)
        assertEquals("98758", result.items.single().videoCode)
    }
}
