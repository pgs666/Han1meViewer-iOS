package com.yenaly.han1meviewer.shared.repository

import com.yenaly.han1meviewer.shared.model.HomePage
import com.yenaly.han1meviewer.shared.network.ConfirmedLogin
import com.yenaly.han1meviewer.shared.network.AnonymousMirror
import com.yenaly.han1meviewer.shared.network.createHan1meHttpClient
import com.yenaly.han1meviewer.shared.parser.KsoupHtmlParser
import com.yenaly.han1meviewer.shared.parser.HtmlParser
import com.yenaly.han1meviewer.shared.session.KtorCookieBridge
import com.yenaly.han1meviewer.shared.session.SessionStore
import io.ktor.client.HttpClient
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpHeaders
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class KtorHomeRepository(
    private val sessionStore: SessionStore,
    private val baseUrl: String = HanimeNetworkDefaults.DEFAULT_BASE_URL,
    client: HttpClient? = null,
    private val parser: HtmlParser = KsoupHtmlParser(baseUrl),
    private val videoLanguageProvider: () -> String = { "zht" },
) : HomeRepository {
    private val cookieBridge = KtorCookieBridge(sessionStore, videoLanguageProvider)
    private val client: HttpClient = client ?: createHan1meHttpClient(saveCookies = cookieBridge::saveResponseCookies)

    override suspend fun getHomePage(requireSession: Boolean): HomePage {
        val response = client.get(baseUrl) {
            header(HttpHeaders.UserAgent, HanimeNetworkDefaults.DEFAULT_USER_AGENT)
            header(HttpHeaders.Accept, "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
            cookieBridge.applyStoredCookies(this, requireSession)
        }
        cookieBridge.saveUnobservedCookies(response)

        val isAlreadyLogin = response.call.request.attributes.getOrNull(ConfirmedLogin) == true
        val body = response.bodyAsText()
        val page = withContext(Dispatchers.Default) { parser.parseHome(body, isAlreadyLogin) }
        return if (response.call.request.attributes.contains(AnonymousMirror)) {
            page.copy(username = null, avatarUrl = null, userId = null, csrfToken = null)
        } else page
    }
}
