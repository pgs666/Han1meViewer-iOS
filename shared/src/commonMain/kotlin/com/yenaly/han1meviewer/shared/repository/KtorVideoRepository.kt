package com.yenaly.han1meviewer.shared.repository

import com.yenaly.han1meviewer.shared.model.HanimeVideo
import com.yenaly.han1meviewer.shared.network.AnonymousMirror
import com.yenaly.han1meviewer.shared.network.createHan1meHttpClient
import com.yenaly.han1meviewer.shared.parser.KsoupHtmlParser
import com.yenaly.han1meviewer.shared.parser.HtmlParser
import com.yenaly.han1meviewer.shared.session.KtorCookieBridge
import com.yenaly.han1meviewer.shared.session.SessionStore
import io.ktor.client.HttpClient
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpHeaders
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import io.ktor.http.parameters

class KtorVideoRepository(
    private val sessionStore: SessionStore,
    private val baseUrl: String = HanimeNetworkDefaults.DEFAULT_BASE_URL,
    client: HttpClient? = null,
    private val parser: HtmlParser = KsoupHtmlParser(baseUrl),
    private val videoLanguageProvider: () -> String = { "zht" },
) : VideoRepository {
    private val cookieBridge = KtorCookieBridge(sessionStore, videoLanguageProvider)
    private val client: HttpClient = client ?: createHan1meHttpClient(saveCookies = cookieBridge::saveResponseCookies)

    override suspend fun getVideo(videoCode: String): HanimeVideo {
        val response = client.get("$baseUrl/watch?v=$videoCode") {
            header(HttpHeaders.UserAgent, HanimeNetworkDefaults.DEFAULT_USER_AGENT)
            header(HttpHeaders.Accept, "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
            cookieBridge.applyStoredCookies(this)
        }
        cookieBridge.saveUnobservedCookies(response)
        requireSuccessfulMutation(response, "Failed to load video.")

        val body = response.bodyAsText()
        val page = withContext(Dispatchers.Default) { parser.parseVideo(body, videoCode) }
        return if (response.call.request.attributes.contains(AnonymousMirror)) {
            page.copy(
                myList = null, isFav = false, currentUserId = null, csrfToken = null,
                artist = page.artist?.copy(subscription = null),
            )
        } else page
    }

    override suspend fun setFavorite(
        videoCode: String,
        userId: String?,
        csrfToken: String?,
        isFavorite: Boolean,
    ) {
        val initialToken = requireMutationCsrfToken(csrfToken)
        val currentUserId = requireMutationUserId(userId)

        suspend fun submitFavorite(token: String): HttpResponse {
            return client.submitSessionForm(
                cookieBridge,
                url = "$baseUrl/like",
                formParameters = parameters {
                    append("like-foreign-id", videoCode)
                    append("like-status", if (isFavorite) "" else "1")
                    append("_token", token)
                    append("like-user-id", currentUserId)
                    append("like-is-positive", "1")
                },
            ) {
                header(HttpHeaders.UserAgent, HanimeNetworkDefaults.DEFAULT_USER_AGENT)
                header("X-CSRF-TOKEN", token)
            }
        }

        val response = submitMutationWithCsrfRetry(
            initialToken = initialToken,
            refreshToken = { fetchFreshCsrfTokenAt(client, cookieBridge, parser, "$baseUrl/watch?v=$videoCode") },
            submit = ::submitFavorite,
        )
        cookieBridge.saveUnobservedCookies(response)
        requireSuccessfulMutation(response, "Failed to update favorite state.")
    }

    override suspend fun setMyListItem(
        listCode: String,
        videoCode: String,
        csrfToken: String?,
        isSelected: Boolean,
    ) {
        val initialToken = requireMutationCsrfToken(csrfToken)

        suspend fun submitListItem(token: String): HttpResponse {
            return client.submitSessionForm(
                cookieBridge,
                url = "$baseUrl/save",
                formParameters = parameters {
                    append("_token", token)
                    append("input_id", listCode)
                    append("video_id", videoCode)
                    append("is_checked", isSelected.toString())
                    append("user_id", "")
                },
            ) {
                header(HttpHeaders.UserAgent, HanimeNetworkDefaults.DEFAULT_USER_AGENT)
                header("X-CSRF-TOKEN", token)
            }
        }

        val response = submitMutationWithCsrfRetry(
            initialToken = initialToken,
            refreshToken = { fetchFreshCsrfTokenAt(client, cookieBridge, parser, "$baseUrl/watch?v=$videoCode") },
            submit = ::submitListItem,
        )
        cookieBridge.saveUnobservedCookies(response)
        requireSuccessfulMutation(response, "Failed to update list state.")
    }

    override suspend fun setArtistSubscription(
        userId: String,
        artistId: String,
        csrfToken: String?,
        isSubscribed: Boolean,
    ) {
        val initialToken = requireMutationCsrfToken(csrfToken)

        suspend fun submitSubscription(token: String): HttpResponse {
            return client.submitSessionForm(
                cookieBridge,
                url = "$baseUrl/subscribe",
                formParameters = parameters {
                    append("_token", token)
                    append("subscribe-user-id", userId)
                    append("subscribe-artist-id", artistId)
                    append("subscribe-status", if (isSubscribed) "" else "1")
                },
            ) {
                header(HttpHeaders.UserAgent, HanimeNetworkDefaults.DEFAULT_USER_AGENT)
                header("X-CSRF-TOKEN", token)
            }
        }

        val response = submitMutationWithCsrfRetry(
            initialToken = initialToken,
            refreshToken = { fetchFreshCsrfTokenAt(client, cookieBridge, parser, baseUrl) },
            submit = ::submitSubscription,
        )
        cookieBridge.saveUnobservedCookies(response)
        requireSuccessfulMutation(response, "Failed to update artist subscription.")
    }
}
