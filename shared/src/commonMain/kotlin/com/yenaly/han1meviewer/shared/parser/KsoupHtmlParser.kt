package com.yenaly.han1meviewer.shared.parser

import com.fleeksoft.ksoup.Ksoup
import com.fleeksoft.ksoup.nodes.Element
import com.yenaly.han1meviewer.shared.model.HanimeInfo
import com.yenaly.han1meviewer.shared.model.HanimeItemType
import com.yenaly.han1meviewer.shared.model.HanimeVideo
import com.yenaly.han1meviewer.shared.model.HomeBanner
import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.model.HomePage
import com.yenaly.han1meviewer.shared.model.HomeSection
import com.yenaly.han1meviewer.shared.model.Artist
import com.yenaly.han1meviewer.shared.model.ArtistSubscription
import com.yenaly.han1meviewer.shared.model.MySubscriptions
import com.yenaly.han1meviewer.shared.model.PageResult
import com.yenaly.han1meviewer.shared.model.PlaybackSource
import com.yenaly.han1meviewer.shared.model.SearchParams
import com.yenaly.han1meviewer.shared.model.SubscriptionItem
import com.yenaly.han1meviewer.shared.model.SubscriptionVideoItem
import com.yenaly.han1meviewer.shared.model.UserPlaylist
import com.yenaly.han1meviewer.shared.model.UserPlaylistPage
import com.yenaly.han1meviewer.shared.model.UserVideoListPage
import com.yenaly.han1meviewer.shared.model.VideoMyList
import com.yenaly.han1meviewer.shared.model.VideoMyListItem
import com.yenaly.han1meviewer.shared.model.VideoPlaylist
import com.yenaly.han1meviewer.shared.model.VideoComment
import com.yenaly.han1meviewer.shared.model.VideoCommentPost
import com.yenaly.han1meviewer.shared.model.VideoComments
import kotlinx.datetime.LocalDate
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class KsoupHtmlParser internal constructor(
    baseUrl: String,
    private val useBackupMediaCdn: () -> Boolean,
) : HtmlParser {
    constructor(baseUrl: String = DEFAULT_BASE_URI) : this(baseUrl, { false })

    private val baseUri = baseUrl.trim().trimEnd('/').ifBlank { DEFAULT_BASE_URI }
    private val isAvSite = baseUri
        .substringAfter("://", baseUri)
        .substringBefore('/')
        .substringBefore(':')
        .equals(AV_SITE_HOST, ignoreCase = true)

    /** Safe bridge used by the iOS custom-mirror connection test. */
    fun validateHome(html: String): String? = runCatching {
        parseHome(html, isAlreadyLogin = false)
    }.exceptionOrNull()?.message

    override fun parseHome(html: String, isAlreadyLogin: Boolean): HomePage {
        val body = parseHtml(html).body()
        val csrfToken = body.selectFirst("input[name=_token]")?.attr("value")
        val userInfo = body.selectFirst("div#user-modal-dp-wrapper")
        val avatarUrl = userInfo?.selectFirst("img")?.absUrl("src")
        val username = userInfo?.selectFirst("#user-modal-name")?.text()
        val userHref = body.selectFirst("#user-modal-trigger")?.attr("href")
        val userId = USER_ID_REGEX.find(userHref.orEmpty())?.groupValues?.getOrNull(1)

        if (isAlreadyLogin && isLoginStateExpired(userHref, username)) {
            throw DomainException(DomainError.Auth("Login state expired. Please sign in again."))
        }

        val bannerWrapper = body.selectFirst("div#home-banner-wrapper")
        val bannerImage = bannerWrapper?.previousElementSibling()
        val bannerTitle = bannerImage?.selectFirst("img")?.attr("alt")
        val bannerPic = bannerImage?.select("img")?.let { images ->
            images.getOrNull(1)?.absUrl("src") ?: images.getOrNull(0)?.absUrl("src")
        }
        val bannerVideoCode = body.select("script")
            .firstOrNull { it.data().contains("watch?v=") }
            ?.data()
            ?.toVideoCode()
            ?: bannerWrapper?.html()?.toVideoCode()
        val banner = if (bannerTitle != null && bannerPic != null) {
            HomeBanner(
                title = bannerTitle,
                description = bannerWrapper.selectFirst("h4")?.ownText(),
                imageUrl = bannerPic,
                videoCode = bannerVideoCode,
            )
        } else null

        val rows = body.select("div#home-rows-wrapper > div")
        val sections = HOME_SECTION_MAPPINGS.mapNotNull { (index, key) ->
            val items = rows.getOrNull(index).toHanimeInfoList()
            if (items.isEmpty()) null else HomeSection(key = key, title = key, items = items)
        }.toMutableList()

        // Only the anime layout contains the trailer rail. On javchu row 13
        // is "watching now"; treating it as a trailer duplicates that row
        // under the misleading "new anime trailer" title.
        val trailerItems = if (isAvSite) {
            emptyList()
        } else {
            rows.getOrNull(NEW_ANIME_TRAILER_INDEX)
                ?.select("a")
                ?.mapNotNull { it.toSimplifiedHanimeInfo() }
                .orEmpty()
        }
        if (trailerItems.isNotEmpty()) {
            sections += HomeSection(
                key = "newAnimeTrailer",
                title = "newAnimeTrailer",
                items = trailerItems,
            )
        }

        return HomePage(
            csrfToken = csrfToken,
            avatarUrl = avatarUrl,
            username = username,
            banner = banner,
            sections = sections,
            userId = userId,
        )
    }

    override fun parseSearch(
        html: String,
        params: SearchParams,
        page: Int,
    ): PageResult<HanimeInfo> {
        val body = parseHtml(html).body()
        val normalContainer = body.selectFirst(".content-padding-new")
        val simplifiedContainer = body.selectFirst(".home-rows-videos-wrapper")
        val items = when {
            normalContainer != null -> normalContainer.toHanimeInfoList()
            simplifiedContainer != null -> simplifiedContainer.children()
                .mapNotNull { it.toSimplifiedHanimeInfo() }
            else -> emptyList()
        }
        return PageResult(
            items = items,
            page = page,
            hasNext = body.hasNextPage(page),
        )
    }

    override fun parseVideo(html: String, videoCode: String): HanimeVideo {
        val useBackupCdn = useBackupMediaCdn()
        val body = parseHtml(html, useBackupCdn).body()
        val title = body.selectFirst("#shareBtn-title")?.text()?.trim().orEmpty()
        val detailWrapper = body.selectFirst("div.video-details-wrapper")
        val caption = detailWrapper?.selectFirst("div[class^=video-caption-text]")
        val uploadInfo = detailWrapper?.selectFirst("div > div > div")?.text()
        val uploadGroups = uploadInfo?.let { VIEW_AND_UPLOAD_TIME_REGEX.find(it)?.groups }
        val uploadTime = uploadGroups?.get(2)?.value?.let { runCatching { LocalDate.parse(it) }.getOrNull() }
        val views = uploadGroups?.get(1)?.value?.trim()

        return HanimeVideo(
            videoCode = videoCode,
            title = title,
            coverUrl = body.selectFirst("video#player")?.absUrl("poster")?.ifBlank { null },
            chineseTitle = caption?.previousElementSibling()?.ownText(),
            description = caption?.ownText(),
            uploadTime = uploadTime,
            views = views,
            tags = parseVideoTags(body),
            sources = parsePlaybackSources(body, useBackupCdn),
            myList = parseVideoMyList(body),
            playlist = parseSeriesPlaylist(body),
            relatedHanimes = parseRelatedVideos(body),
            artist = parseArtist(body),
            favTimes = body.selectFirst("input[name=likes-count]")?.attr("value")?.toIntOrNull(),
            isFav = body.selectFirst("input[name=like-status]")?.attr("value") == "1",
            csrfToken = body.selectFirst("input[name=_token]")?.attr("value"),
            currentUserId = body.selectFirst("input[name=like-user-id]")?.attr("value"),
            originalComic = body.selectFirst("a.video-comic-btn")?.attr("href"),
        )
    }

    override fun parseSubscriptions(html: String, page: Int): MySubscriptions {
        val body = parseHtml(html).body()
        val subscriptionsRoot = body.selectFirst("div.subscriptions-nav")
            ?: return MySubscriptions(
                subscriptions = emptyList(),
                subscriptionVideos = emptyList(),
                page = page,
                hasNext = false,
                authRequired = true,
            )
        val subscriptionVideosRoot = body.selectFirst("div.content-padding-new")
            ?: return MySubscriptions(
                subscriptions = emptyList(),
                subscriptionVideos = emptyList(),
                page = page,
                hasNext = false,
                authRequired = true,
            )

        val artists = subscriptionsRoot.select("div.subscriptions-artist-card").mapNotNull { card ->
            val avatarUrl = card.select("img").getOrNull(1)?.absUrl("src")
                ?.ifBlank { card.select("img").getOrNull(1)?.attr("src") }
                ?: return@mapNotNull null
            val artistName = card.selectFirst("div.card-mobile-title")?.text()?.trim()
                ?: return@mapNotNull null

            SubscriptionItem(
                artistName = artistName,
                avatarUrl = avatarUrl,
            )
        }

        val videos = subscriptionVideosRoot.select("div[class^=video-item-container]").mapNotNull { videoCard ->
            val detailUrl = videoCard.selectFirst("a[class^=video-link]")?.absUrl("href")
                ?.ifBlank { videoCard.selectFirst("a[class^=video-link]")?.attr("href") }
                ?: return@mapNotNull null
            val videoCode = detailUrl.toVideoCode() ?: return@mapNotNull null
            val coverUrl = videoCard.select("img[class^=main-thumb]").getOrNull(0)?.absUrl("src")
                ?.ifBlank { videoCard.select("img[class^=main-thumb]").getOrNull(0)?.attr("src") }
                ?: return@mapNotNull null
            val title = videoCard.attr("title").trim().ifBlank {
                videoCard.selectFirst("div.title, h4.video-title")?.text()?.trim().orEmpty()
            }
            if (title.isBlank()) return@mapNotNull null

            val thumbContainer = videoCard.select("div[class^=thumb-container]")
            val artistUploadParts = videoCard.select("div.subtitle a").toSubtitleMetadataParts()

            SubscriptionVideoItem(
                title = title,
                coverUrl = coverUrl,
                videoCode = videoCode,
                duration = thumbContainer.select("div[class^=duration]").text().ifBlank { null },
                views = thumbContainer.select("div[class^=stat-item]").getOrNull(1)?.text(),
                reviews = videoCard.selectFirst(".stats-container .stat-item")?.text()?.replace("thumb_up", "")?.trim(),
                currentArtist = artistUploadParts.getOrNull(0),
                uploadTime = artistUploadParts.getOrNull(1),
            )
        }

        return MySubscriptions(
            subscriptions = artists,
            subscriptionVideos = videos,
            page = page,
            hasNext = page < (body.parseMaxPage() ?: 1),
        )
    }

    override fun parseUserVideoList(html: String, page: Int): UserVideoListPage {
        val body = parseHtml(html).body()
        val csrfToken = body.selectFirst("input[name=_token]")?.attr("value")
        val description = body.selectFirst("#playlist-show-description")?.ownText()
            ?: body.selectFirst("p.playlist-description")?.text()
        val container = body.selectFirst(".horizontal-row")
            ?: body.selectFirst(".playlist-video-list")
        val items = container.toHanimeInfoList("div[class^=user-tab-item-wrapper]")

        return UserVideoListPage(
            items = items,
            listDescription = description,
            csrfToken = csrfToken,
            page = page,
            hasNext = body.hasNextPage(page),
        )
    }

    override fun parseUserPlaylists(html: String, page: Int): UserPlaylistPage {
        val body = parseHtml(html).body()
        val csrfToken = body.selectFirst("input[name=_token]")?.attr("value")
        val playlists = body.select(".user-tab-item-wrapper").mapNotNull { item ->
            val detailUrl = item.selectFirst("a.video-link")?.absUrl("href")
                ?.ifBlank { item.selectFirst("a.video-link")?.attr("href") }
                ?: return@mapNotNull null
            val listCode = detailUrl.substringAfter("list=", missingDelimiterValue = "").takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            val title = item.selectFirst(".title")?.ownText()?.trim()?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            val total = item.selectFirst(".stat-item")
                ?.text()
                ?.filter { char -> char.isDigit() }
                ?.toIntOrNull() ?: -1
            val coverUrl = item.selectFirst("img.main-thumb")?.absUrl("src")
                ?.ifBlank { item.selectFirst("img.main-thumb")?.attr("src") }

            UserPlaylist(
                listCode = listCode,
                title = title,
                total = total,
                coverUrl = coverUrl,
            )
        }

        return UserPlaylistPage(
            playlists = playlists,
            csrfToken = csrfToken,
            page = page,
            hasNext = body.hasNextPage(page),
        )
    }

    override fun parseComments(json: String): VideoComments {
        val html = json.htmlField("comments").let {
            if (useBackupMediaCdn()) it.replaceBackupMediaCdnHostsInText() else it
        }
        val body = parseHtml(html).body()
        val csrfToken = body.selectFirst("input[name=_token]")?.attr("value")
        val currentUserId = body.selectFirst("input[name=comment-user-id]")?.attr("value")
        val commentsRoot = body.getElementById("comment-start")
        val comments = commentsRoot
            ?.children()
            ?.chunked(4)
            ?.mapNotNull { elements ->
                elements.toCommentWrapper()?.toVideoComment(isChildComment = false)
            }
            .orEmpty()

        return VideoComments(
            comments = comments,
            currentUserId = currentUserId,
            csrfToken = csrfToken,
        )
    }

    override fun parseCommentReplies(json: String): VideoComments {
        val html = json.htmlField("replies").let {
            if (useBackupMediaCdn()) it.replaceBackupMediaCdnHostsInText() else it
        }
        val replyStart = parseHtml(html).body().selectFirst("div[id^=reply-start]")
            ?: return VideoComments(comments = emptyList())

        val comments = replyStart.children()
            .chunked(2)
            .mapNotNull { elements ->
                val basic = elements.getOrNull(0) ?: return@mapNotNull null
                val post = elements.getOrNull(1)
                basic.toVideoComment(isChildComment = true, postElement = post)
            }

        return VideoComments(comments = comments)
    }

    private fun parsePlaybackSources(body: Element, useBackupCdn: Boolean): List<PlaybackSource> {
        val declaredSources = body.selectFirst("video#player")
            ?.children()
            ?.mapNotNull { source ->
                val url = source.absUrl("src").ifBlank { source.attr("src") }
                if (url.isBlank()) return@mapNotNull null
                PlaybackSource(
                    label = source.attr("size")
                        .ifBlank { "auto" }
                        .let { label -> if (label.endsWith("P")) label else "${label}P" },
                    url = url,
                    contentType = source.attr("type").ifBlank { null },
                    isDefault = source.hasAttr("selected"),
                )
            }
            .orEmpty()
            .sortedBy { source ->
                source.label.removeSuffix("P").toIntOrNull()?.let { -it } ?: Int.MAX_VALUE
            }
        if (declaredSources.isNotEmpty()) return declaredSources

        val fallbackUrl = body.selectFirst("div#player-div-wrapper")
            ?.select("script")
            ?.firstNotNullOfOrNull { script ->
                VIDEO_SOURCE_REGEX.find(script.data())?.groupValues?.getOrNull(1)
            }
        return fallbackUrl
            ?.let { url ->
                val mediaUrl = if (useBackupCdn) url.withBackupMediaCdnHost() else url
                listOf(PlaybackSource(label = "auto", url = mediaUrl, isDefault = true))
            }
            .orEmpty()
    }

    private fun parseVideoTags(body: Element): List<String> {
        // Only the first child href is the real tag. Quick-action add/remove
        // controls use a different structure, so no locale-specific blacklist
        // is needed.
        return body.select(".single-video-tag")
            .mapNotNull { tag -> tag.children().firstOrNull()?.takeIf { it.hasAttr("href") }?.text() }
            .map { tag -> tag.substringBefore(" (").removePrefix("#").trim() }
            .filter { it.isNotEmpty() }
    }

    private fun parseVideoMyList(body: Element): VideoMyList {
        val items = body.select("div[class~=playlist-checkbox-wrapper]").mapNotNull { wrapper ->
            val input = wrapper.selectFirst("input") ?: return@mapNotNull null
            val code = input.attr("id").takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val title = wrapper.selectFirst("span")?.ownText()?.trim()?.takeIf { it.isNotBlank() }
                ?: return@mapNotNull null
            VideoMyListItem(
                code = code,
                title = title,
                isSelected = input.hasAttr("checked"),
            )
        }
        return VideoMyList(
            isWatchLater = body.selectFirst("#playlist-save-checkbox input")?.hasAttr("checked") == true,
            items = items,
        )
    }

    private fun parseSeriesPlaylist(body: Element): VideoPlaylist? {
        val wrapper = body.selectFirst("div.video-playlist-wrapper, div#video-playlist-wrapper")
            ?: return null
        val items = wrapper.selectFirst("#playlist-scroll")?.children().orEmpty()
        val usesCurrentLayout = items.firstOrNull()?.hasClass("playlist-hover-wrap") == true
        val videos = items.mapNotNull { item -> parseSeriesVideo(item, usesCurrentLayout) }
        val name = if (usesCurrentLayout) {
            wrapper.selectFirst("#playlist-top-block h4 a")?.text()?.trim()
        } else {
            wrapper.selectFirst("div > div > h4")?.text()?.trim()
        }
        return VideoPlaylist(name = name, videos = videos)
    }

    private fun parseSeriesVideo(item: Element, usesCurrentLayout: Boolean): HanimeInfo? {
        if (item.tagName() == "a") return null

        val link = item.selectFirst("div > a")
        val detailUrl = if (usesCurrentLayout) {
            item.absUrl("data-href").ifBlank { item.attr("data-href") }
        } else {
            link?.absUrl("href")?.ifBlank { link.attr("href") }
        } ?: return null
        val videoCode = detailUrl.toVideoCode() ?: return null
        val panel = item.selectFirst("div[class^=card-mobile-panel]")
        val coverElement = if (usesCurrentLayout) {
            item.selectFirst(".thumb-container img.main-thumb")
        } else {
            panel?.select("div > div > div > img")?.getOrNull(1) ?: panel?.selectFirst("img")
        }
        val coverUrl = coverElement?.absUrl("src")?.ifBlank { coverElement.attr("src") }
        val title = if (usesCurrentLayout) {
            item.selectFirst("h4.video-title a")?.text()?.trim()
        } else {
            coverElement?.attr("alt")?.trim()?.takeIf { it.isNotBlank() }
                ?: panel?.selectFirst("div.title, h4.video-title")?.text()?.trim()
        } ?: return null

        val duration: String?
        val views: String?
        val reviews: String?
        val artist: String?
        val genre: String?
        val uploadTime: String?
        if (usesCurrentLayout) {
            val stats = item.select(".thumb-container .stat-item")
            duration = item.selectFirst(".thumb-container .duration")?.text()?.trim()?.ifBlank { null }
            reviews = stats.firstOrNull()?.ownText()?.trim()?.ifBlank { null }
            views = stats.getOrNull(1)?.text()?.trim()?.ifBlank { null }
            artist = item.selectFirst(".meta-author a")?.text()?.trim()?.ifBlank { null }
            genre = item.selectFirst(".meta-stats a")?.text()?.trim()?.ifBlank { null }
            uploadTime = item.selectFirst(".meta-stats span")?.text()?.trim()?.ifBlank { null }
        } else {
            val metadata = panel?.select("div[class*=card-mobile-duration]")
            duration = metadata?.firstOrNull()?.text()?.trim()?.ifBlank { null }
            views = metadata?.getOrNull(2)?.text()?.substringBefore("次")?.trim()?.ifBlank { null }
            reviews = panel?.select("div.card-mobile-duration.card-playlist-large")
                ?.firstOrNull()?.ownText()?.trim()?.ifBlank { null }
            artist = panel?.selectFirst("a.card-mobile-user")?.text()?.trim()?.ifBlank { null }
            genre = null
            uploadTime = null
        }

        return HanimeInfo(
            title = title,
            videoCode = videoCode,
            coverUrl = coverUrl,
            detailUrl = detailUrl,
            duration = duration,
            views = views,
            uploadTime = uploadTime,
            genre = genre,
            reviews = reviews,
            currentArtist = artist,
            isPlaying = if (usesCurrentLayout) {
                item.hasClass("videos-scroll")
            } else {
                panel?.select("div > div > div > div")?.firstOrNull()?.text()?.contains("播放") == true
            },
            itemType = HanimeItemType.Normal,
        )
    }

    private fun parseRelatedVideos(body: Element): List<HanimeInfo> {
        return body.selectFirst("#related-tabcontent").toRelatedHanimeInfoList()
    }

    private fun parseArtist(body: Element): Artist? {
        val nameElement = body.selectFirst("#video-artist-name") ?: return null
        val name = nameElement.text().trim().takeIf { it.isNotBlank() } ?: return null
        val genre = nameElement.nextElementSibling()?.text()?.trim()?.takeIf { it.isNotBlank() }
            ?: return null
        val subscription = body.selectFirst("#video-subscribe-form")?.let { form ->
            val userId = form.selectFirst("input[name=subscribe-user-id]")?.attr("value")
            val artistId = form.selectFirst("input[name=subscribe-artist-id]")?.attr("value")
            val status = form.selectFirst("input[name=subscribe-status]")?.attr("value")
            if (userId != null && artistId != null && status != null) {
                ArtistSubscription(
                    userId = userId,
                    artistId = artistId,
                    isSubscribed = status == "1",
                )
            } else {
                null
            }
        }
        return Artist(
            name = name,
            avatarUrl = body
                .select("div.video-details-wrapper > div > a > div > img[style*='position: absolute'][style*='border-radius: 50%']")
                .attr("src"),
            genre = genre,
            subscription = subscription,
        )
    }

    private fun Element?.toHanimeInfoList(
        selector: String = "div[class^=horizontal-card]",
    ): List<HanimeInfo> = this?.select(selector)?.mapNotNull { it.toNormalHanimeInfo() }.orEmpty()

    private fun Element?.toRelatedHanimeInfoList(): List<HanimeInfo> {
        if (this == null) return emptyList()
        val normalItems = toHanimeInfoList()
        if (normalItems.isNotEmpty()) return normalItems

        return children()
            .flatMap { child ->
                child.select("a").mapNotNull { link ->
                    val simplified = link.toSimplifiedHanimeInfo()
                    if (simplified != null) {
                        simplified
                    } else {
                        link.selectFirst(".home-rows-videos-div")
                            ?.let { wrapper ->
                                val detailUrl = link.absUrl("href").ifBlank { link.attr("href") }
                                val videoCode = detailUrl.toVideoCode()
                                val coverUrl = wrapper.selectFirst("img")?.absUrl("src")
                                    ?.ifBlank { wrapper.selectFirst("img")?.attr("src") }
                                val title = wrapper.selectFirst("div.home-rows-videos-title, div[class$=title]")
                                    ?.text()
                                    ?.trim()
                                if (videoCode != null && coverUrl != null && title != null) {
                                    HanimeInfo(
                                        title = title,
                                        videoCode = videoCode,
                                        coverUrl = coverUrl,
                                        detailUrl = detailUrl,
                                        itemType = HanimeItemType.Simplified,
                                    )
                                } else {
                                    null
                                }
                            }
                    }
                }
            }
            .distinctBy { it.videoCode }
    }

    private fun Element.toNormalHanimeInfo(): HanimeInfo? {
        val title = selectFirst("div.title, h4.video-title")?.text()?.trim()
        val coverUrl = select("img").getOrNull(0)?.absUrl("src")?.ifBlank { select("img").getOrNull(0)?.attr("src") }
        val detailUrl = select("a").getOrNull(0)?.absUrl("href")?.ifBlank { select("a").getOrNull(0)?.attr("href") }
        val videoCode = detailUrl?.toVideoCode()
        if (title == null || coverUrl == null || videoCode == null) return null

        val durationAndViews = select("div[class^=thumb-container]")
        val artistUploadParts = select("div.subtitle a, div.video-meta-data a").toSubtitleMetadataParts()

        return HanimeInfo(
            title = title,
            coverUrl = coverUrl,
            videoCode = videoCode,
            detailUrl = detailUrl,
            duration = durationAndViews.select("div[class^=duration]").text().ifBlank { null },
            views = durationAndViews.select("div[class^=stat-item]").getOrNull(1)?.text(),
            uploadTime = artistUploadParts.getOrNull(1),
            currentArtist = artistUploadParts.getOrNull(0),
            reviews = selectFirst(".stats-container .stat-item")?.text()?.replace("thumb_up", "")?.trim(),
            itemType = HanimeItemType.Normal,
        )
    }

    private fun Element.toSimplifiedHanimeInfo(): HanimeInfo? {
        val detailUrl = absUrl("href").ifBlank { attr("href") }
        val videoCode = detailUrl.toVideoCode()
        val coverUrl = selectFirst("img")?.absUrl("src")?.ifBlank { selectFirst("img")?.attr("src") }
        val title = selectFirst("div.home-rows-videos-title, div[class$=title]")?.text()
        if (videoCode == null || coverUrl == null || title == null) return null
        return HanimeInfo(
            title = title,
            videoCode = videoCode,
            coverUrl = coverUrl,
            detailUrl = detailUrl,
            itemType = HanimeItemType.Simplified,
        )
    }

    private fun List<Element>.toCommentWrapper(): Element? {
        if (isEmpty()) return null
        return Element("div").appendChildren(this)
    }

    private fun parseHtml(html: String, useBackupCdn: Boolean = useBackupMediaCdn()) =
        Ksoup.parse(html, baseUri).apply {
            if (useBackupCdn) {
                rewriteMediaAttribute("img[src], video[src], source[src]", "src")
                rewriteMediaAttribute("video[poster]", "poster")
            }
        }

    private fun Element.rewriteMediaAttribute(selector: String, attribute: String) {
        for (element in select(selector)) {
            val original = element.attr(attribute)
            val rewritten = original.withBackupMediaCdnHost()
            if (rewritten != original) element.attr(attribute, rewritten)
        }
    }

    private fun String.htmlField(fieldName: String): String {
        return runCatching {
            Json.parseToJsonElement(this)
                .jsonObject[fieldName]
                ?.jsonPrimitive
                ?.contentOrNull
                .orEmpty()
        }.getOrDefault("")
    }

    private fun Element.toVideoComment(
        isChildComment: Boolean,
        postElement: Element? = this,
    ): VideoComment? {
        val avatarUrl = selectFirst("img")?.absUrl("src")
            ?.ifBlank { selectFirst("img")?.attr("src") }
            ?: return null
        val textClass = getElementsByClass("comment-index-text")
        val nameAndDateClass = textClass.firstOrNull()
        val username = nameAndDateClass?.selectFirst("a")?.ownText()?.trim()?.takeIf { it.isNotBlank() }
            ?: return null
        val date = nameAndDateClass.selectFirst("span")?.ownText()?.trim()?.takeIf { it.isNotBlank() }
            ?: return null
        val content = textClass.getOrNull(1)?.text()?.trim()?.takeIf { it.isNotBlank() }
            ?: return null
        val commentLikesCount = postElement
            ?.selectFirst("input[name=comment-likes-count]")
            ?.attr("value")
            ?.toIntOrNull()
        val commentLikesSum = postElement
            ?.selectFirst("input[name=comment-likes-sum]")
            ?.attr("value")
            ?.toIntOrNull()
        // Mirror Android: thumbUp comes from the 2nd `span[style]`'s text in
        // the like form. For top-level comments that lives under
        // `#comment-like-form-wrapper`; for replies the post element itself
        // holds the spans (no wrapper). Fall back to the hidden likes-sum /
        // likes-count inputs only when the span isn't a parseable number
        // (iOS-only robustness; the original uses the span text directly).
        val likeFormWrapper = postElement?.selectFirst("#comment-like-form-wrapper") ?: postElement
        val spanThumbUp = likeFormWrapper
            ?.select("span[style]")
            ?.getOrNull(1)
            ?.text()
            ?.toIntOrNull()
        val thumbUp = spanThumbUp ?: commentLikesSum ?: commentLikesCount
        val id = selectFirst("div[id^=reply-section-wrapper]")
            ?.id()
            ?.substringAfterLast("-")
            ?.takeIf { it.isNotBlank() }
        val replyCount = COMMENT_COUNT_REGEX.find(select("div.load-replies-btn").text())
            ?.value
            ?.toIntOrNull()

        return VideoComment(
            avatarUrl = avatarUrl,
            username = username,
            date = date,
            content = content,
            thumbUp = thumbUp,
            isChildComment = isChildComment,
            hasMoreReplies = !isChildComment && selectFirst("div[class^=load-replies-btn]") != null,
            replyCount = replyCount,
            id = id,
            post = VideoCommentPost(
                foreignId = postElement?.selectFirst("input[name=foreign_id]")?.attr("value")?.takeIf { it.isNotBlank() },
                isPositive = postElement?.selectFirst("input[name=is_positive]")?.attr("value") == "1",
                likeUserId = postElement?.selectFirst("input[name=comment-like-user-id]")?.attr("value")?.takeIf { it.isNotBlank() },
                commentLikesCount = commentLikesCount,
                commentLikesSum = commentLikesSum,
                likeCommentStatus = postElement?.selectFirst("input[name=like-comment-status]")?.attr("value") == "1",
                unlikeCommentStatus = postElement?.selectFirst("input[name=unlike-comment-status]")?.attr("value") == "1",
            ),
            redirectUrl = "",
            reportableId = selectFirst("span.report-btn")?.attr("data-reportable-id")?.takeIf { it.isNotBlank() },
            reportableType = selectFirst("span.report-btn")?.attr("data-reportable-type")?.takeIf { it.isNotBlank() },
        )
    }

    private fun String.toVideoCode(): String? = VIDEO_CODE_REGEX.find(this)?.groupValues?.getOrNull(1)

    private fun List<Element>.toSubtitleMetadataParts(): List<String> {
        val parts = map { it.text().trim() }.filter { it.isNotEmpty() }
        if (parts.size != 1) return parts

        val value = parts.single()
        val date = ISO_DATE_REGEX.find(value)?.value ?: return parts
        val artist = value.substringBefore(date).trim().trim('-', '/', '|', ' ', '•')
        return listOf(artist, date).filter { it.isNotEmpty() }
    }

    private fun Element.hasNextPage(page: Int): Boolean {
        return page < (parseMaxPage() ?: page)
    }

    private fun Element.parseMaxPage(): Int? {
        return select("ul.pagination")
            .lastOrNull()
            ?.select("a.page-link[href]")
            ?.mapNotNull { link ->
                PAGE_REGEX.find(link.attr("href"))?.groupValues?.getOrNull(1)?.toIntOrNull()
            }
            ?.maxOrNull()
    }

    private fun isLoginStateExpired(userHref: String?, username: String?): Boolean {
        return userHref.isNullOrBlank() || userHref.contains("/login") || username.isNullOrBlank()
    }

    private companion object {
        val VIDEO_CODE_REGEX = Regex("""(?:watch\?v=|/videos/|/watch/)(\d+)""")
        val PAGE_REGEX = Regex("""[?&]page=(\d+)""")
        val ISO_DATE_REGEX = Regex("""\d{4}-\d{2}-\d{2}""")
        val USER_ID_REGEX = Regex("""/user/(\d+)""")
        val VIDEO_SOURCE_REGEX = Regex("""const source = ["'`](.+?)["'`]""")
        const val DEFAULT_BASE_URI = "https://hanime1.me"
        const val AV_SITE_HOST = "javchu.com"
        val VIEW_AND_UPLOAD_TIME_REGEX = Regex("""(?:觀看次數|观看次数|Views?)[:：]\s*(.+?)(?:次|views?)?\s+(\d{4}-\d{2}-\d{2})""", RegexOption.IGNORE_CASE)
        val COMMENT_COUNT_REGEX = Regex("""\d+""")
        val HOME_SECTION_MAPPINGS = listOf(
            0 to "latestRelease",
            1 to "latestHanime",
            2 to "ecchiAnime",
            3 to "shortEpisodeAnime",
            5 to "motionAnime",
            6 to "threeDCG",
            7 to "twoPointFiveDAnime",
            8 to "twoDAnime",
            10 to "aiGenerated",
            11 to "mmd",
            12 to "cosplay",
            13 to "watchingNow",
        )

        // Non-AV layout: the trailer rail reuses cosplay's row index. See
        // Parser.homePageVer2 (Android). Kept separate from the generic
        // mappings because it parses as simplified units.
        const val NEW_ANIME_TRAILER_INDEX = 12
    }

    override fun extractCsrfToken(html: String): String? {
        val body = Ksoup.parse(html).body()
        return body.selectFirst("input[name=_token]")?.attr("value")?.takeIf { it.isNotBlank() }
    }
}
