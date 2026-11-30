package com.yenaly.han1meviewer.shared.parser

import com.yenaly.han1meviewer.shared.model.SearchParams
import kotlin.test.Test
import kotlin.test.assertEquals

class BackupMediaCdnTest {
    @Test
    fun rewritesOnlyTheExactHostAndPreservesSignedUrl() {
        val suffix = "/media%20file.mp4?key=a%2Bb&origin=vdownload.hembed.com#t=10"
        assertEquals(
            "https://1497203185.rsc.cdn77.org$suffix",
            "https://VDOWNLOAD.HEMBED.COM$suffix".withBackupMediaCdnHost(),
        )
        assertEquals(
            "<img src=\"https://1497203185.rsc.cdn77.org/avatar.jpg\">",
            "<img src=\"https://vdownload.hembed.com/avatar.jpg\">".replaceBackupMediaCdnHostsInText(),
        )
        listOf(
            "https://vdownload.hembed.com.evil.example/media.mp4",
            "https:/media.mp4",
            "https://other.example/vdownload.hembed.com/image.jpg",
            "/media/vdownload.hembed.com/file.mp4",
            "file:///vdownload.hembed.com/file.mp4",
        ).forEach { url -> assertEquals(url, url.withBackupMediaCdnHost()) }
    }

    @Test
    fun readsCurrentPreferenceOnEachVideoLoad() {
        val html = """
            <h1 id="shareBtn-title">vdownload.hembed.com</h1>
            <input name="_token" value="vdownload.hembed.com">
            <video id="player" poster="//vdownload.hembed.com/poster.jpg">
                <source size="1080" src="https://vdownload.hembed.com/video.mp4?token=a%2Bb&amp;id=1">
                <source size="720" src="https://other.example/video.mp4">
            </video>
        """.trimIndent()
        val primary = "https://vdownload.hembed.com/video.mp4?token=a%2Bb&id=1"
        val backup = "https://1497203185.rsc.cdn77.org/video.mp4?token=a%2Bb&id=1"
        assertEquals(primary, KsoupHtmlParser().parseVideo(html, "1").sources.first().url)

        var enabled = false
        val parser = KsoupHtmlParser("https://hanime1.me") { enabled }
        assertEquals(primary, parser.parseVideo(html, "1").sources.first().url)
        enabled = true
        val video = parser.parseVideo(html, "1")
        assertEquals(listOf(backup, "https://other.example/video.mp4"), video.sources.map { it.url })
        assertEquals("https://1497203185.rsc.cdn77.org/poster.jpg", video.coverUrl)
        assertEquals("vdownload.hembed.com", video.title)
        assertEquals("vdownload.hembed.com", video.csrfToken)
        enabled = false
        assertEquals(primary, parser.parseVideo(html, "1").sources.first().url)
    }

    @Test
    fun rewritesScriptPlaybackFallbackAndSearchCover() {
        val parser = KsoupHtmlParser("https://hanime1.me") { true }
        val videoHtml = """
            <div id="player-div-wrapper">
                <script>const source = "https://vdownload.hembed.com/stream.m3u8?key=a%2Bb";</script>
            </div>
        """.trimIndent()
        assertEquals(
            "https://1497203185.rsc.cdn77.org/stream.m3u8?key=a%2Bb",
            parser.parseVideo(videoHtml, "1").sources.single().url,
        )
        val searchHtml = """
            <div class="content-padding-new">
                <div class="horizontal-card">
                    <a href="/watch?v=12345"></a>
                    <img src="https://vdownload.hembed.com/cover.jpg">
                    <div class="title">Video</div>
                </div>
            </div>
        """.trimIndent()
        val item = parser.parseSearch(searchHtml, SearchParams(keyword = ""), page = 1).items.single()
        assertEquals("https://1497203185.rsc.cdn77.org/cover.jpg", item.coverUrl)
        assertEquals("https://hanime1.me/watch?v=12345", item.detailUrl)
    }
}
