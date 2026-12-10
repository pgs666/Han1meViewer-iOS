package com.yenaly.han1meviewer.shared.network

import com.yenaly.han1meviewer.shared.model.DomainError
import com.yenaly.han1meviewer.shared.model.DomainException
import com.yenaly.han1meviewer.shared.test.runTest
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.request.post
import io.ktor.client.statement.bodyAsText
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

private const val CF_BODY = "<html><script>window._cf_chl_opt={}</script></html>"
private const val CF_IP_BLOCK_BODY = """<title>Attention Required! | Cloudflare</title>
    <h1 data-translate="block_headline">Sorry, you have been blocked</h1>
    <span>Cloudflare Ray ID: abc123</span>"""

class DomainFallbackTest {
    @Test
    fun readGetFallsBackToBackupDomainWhenPrimaryCloudflareBlocked() = runTest {
        val hostsTried = mutableListOf<String>()
        val engine = MockEngine { request ->
            hostsTried += request.url.host
            if (request.url.host == "hanime1.me") {
                respond(CF_BODY, HttpStatusCode.ServiceUnavailable, headersOf())
            } else {
                respond("ok-from-backup", HttpStatusCode.OK)
            }
        }
        val client = createHan1meHttpClient(engine = engine)

        val body = client.get("https://hanime1.me/").bodyAsText()

        assertEquals("ok-from-backup", body)
        assertEquals("hanime1.me", hostsTried.first())
        assertTrue(hostsTried.size >= 2, "expected a fallback attempt on a backup host")
        assertTrue(hostsTried.drop(1).all { it != "hanime1.me" }, "retries must target backup hosts")
    }

    @Test
    fun http403WithCloudflareBodyWithoutMitigationHeaderIsDetectedAndFallsBackWithinAnimeMirrorsOnly() = runTest {
        val hostsTried = mutableListOf<String>()
        val engine = MockEngine { request ->
            hostsTried += request.url.host
            respond(CF_BODY, HttpStatusCode.Forbidden, headersOf())
        }
        val client = createHan1meHttpClient(engine = engine)

        val error = assertFailsWith<DomainException> {
            client.get("https://hanime1.me/")
        }

        assertTrue(error.error is DomainError.CloudflareBlocked, "expected CloudflareBlocked, got ${error.error}")
        assertEquals(listOf("hanime1.me", "hanime1.com", "hanimeone.me"), hostsTried)
        assertFalse("javchu.com" in hostsTried, "anime fallback must never route to AV site javchu.com")
    }

    @Test
    fun http403IpBlockWinsOverChallengeDetection() = runTest {
        val engine = MockEngine {
            respond(CF_IP_BLOCK_BODY, HttpStatusCode.Forbidden, headersOf("cf-mitigated", "challenge"))
        }
        val client = createHan1meHttpClient(engine = engine)

        val error = assertFailsWith<DomainException> {
            client.get("https://hanime1.me/") { header(HttpHeaders.Cookie, "session=1") }
        }

        assertTrue(error.error is DomainError.IpBlocked, "expected IpBlocked, got ${error.error}")
    }

    @Test
    fun plainHttp403RemainsNetwork403() = runTest {
        val engine = MockEngine {
            respond("<html>Access Denied</html>", HttpStatusCode.Forbidden, headersOf())
        }
        val client = createHan1meHttpClient(engine = engine)

        val error = assertFailsWith<DomainException> {
            client.get("https://hanime1.me/") { header(HttpHeaders.Cookie, "session=1") }
        }

        val network = error.error as? DomainError.Network
        assertEquals(403, network?.statusCode)
    }

    @Test
    fun postMutationDoesNotRotateDomain() = runTest {
        val hostsTried = mutableListOf<String>()
        val engine = MockEngine { request ->
            hostsTried += request.url.host
            respond(CF_BODY, HttpStatusCode.ServiceUnavailable, headersOf())
        }
        val client = createHan1meHttpClient(engine = engine)

        runCatching { client.post("https://hanime1.me/like") }

        assertTrue(hostsTried.all { it == "hanime1.me" }, "POST must never rotate domains, got: $hostsTried")
    }
}
