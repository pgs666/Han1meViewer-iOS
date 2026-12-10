package com.yenaly.han1meviewer.shared.session

import com.yenaly.han1meviewer.shared.db.Han1meDatabase
import com.yenaly.han1meviewer.shared.model.SessionCookie
import com.yenaly.han1meviewer.shared.util.currentEpochMillis
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class SqlDelightSessionStore(
    private val database: Han1meDatabase,
) : SessionStore {
    private val lock = Mutex()
    private var cachedCookies: MutableMap<CookieKey, SessionCookie>? = null

    override suspend fun loadCookies(): List<SessionCookie> = withContext(Dispatchers.Default) {
        lock.withLock {
            val now = currentEpochMillis()
            val cache = cachedCookies
            if (cache == null) {
                database.sessionCookieQueries.deleteExpired(now)
                val rows = database.sessionCookieQueries.selectAll(::mapCookie).executeAsList()
                val loaded = LinkedHashMap<CookieKey, SessionCookie>(rows.size)
                rows.forEach { cookie -> loaded[cookie.key()] = cookie }
                cachedCookies = loaded
                return@withLock loaded.values.toList()
            }

            val expiredKeys = cache.entries
                .filter { (_, cookie) -> cookie.expiresAtEpochMillis != null && cookie.expiresAtEpochMillis <= now }
                .map { it.key }
            if (expiredKeys.isNotEmpty()) {
                expiredKeys.forEach { cache.remove(it) }
                database.sessionCookieQueries.deleteExpired(now)
            }
            cache.values.toList()
        }
    }

    override suspend fun saveCookies(cookies: List<SessionCookie>) = withContext(Dispatchers.Default) {
        if (cookies.isEmpty()) return@withContext
        lock.withLock {
            val deduplicated = LinkedHashMap<CookieKey, SessionCookie>(cookies.size)
            cookies.forEach { cookie -> deduplicated[cookie.key()] = cookie }
            val uniqueCookies = deduplicated.values.toList()
            val cache = cachedCookies
            val changed = if (cache != null) {
                uniqueCookies.filter { cookie -> cache[cookie.key()] != cookie }
            } else {
                uniqueCookies
            }
            if (changed.isEmpty()) return@withLock

            database.transaction {
                changed.forEach { cookie ->
                    database.sessionCookieQueries.upsert(
                        name = cookie.name,
                        value_ = cookie.value,
                        domain = cookie.domain,
                        path = cookie.path,
                        expires_at_epoch_millis = cookie.expiresAtEpochMillis,
                        secure = if (cookie.secure) 1L else 0L,
                        http_only = if (cookie.httpOnly) 1L else 0L,
                    )
                }
            }
            if (cache != null) {
                changed.forEach { cookie -> cache[cookie.key()] = cookie }
            }
        }
    }

    override suspend fun clear() = withContext(Dispatchers.Default) {
        lock.withLock {
            database.sessionCookieQueries.deleteAll()
            cachedCookies?.clear()
        }
        Unit
    }

    override suspend fun clearLoginCookies(domain: String) = withContext(Dispatchers.Default) {
        lock.withLock {
            database.transaction {
                database.sessionCookieQueries.selectAll(::mapCookie).executeAsList()
                    .filter { cookie -> cookie.name != "cf_clearance" && cookie.matchesDomain(domain) }
                    .forEach { cookie ->
                        database.sessionCookieQueries.deleteByKey(cookie.name, cookie.domain, cookie.path)
                    }
            }
            cachedCookies?.entries?.removeAll { (_, cookie) ->
                cookie.name != "cf_clearance" && cookie.matchesDomain(domain)
            }
        }
        Unit
    }

    override suspend fun clearCookiesByName(domain: String, name: String) = withContext(Dispatchers.Default) {
        lock.withLock {
            database.transaction {
                database.sessionCookieQueries.selectAll(::mapCookie).executeAsList()
                    .filter { cookie -> cookie.name == name && cookie.matchesDomain(domain) }
                    .forEach { cookie ->
                        database.sessionCookieQueries.deleteByKey(cookie.name, cookie.domain, cookie.path)
                    }
            }
            cachedCookies?.entries?.removeAll { (_, cookie) ->
                cookie.name == name && cookie.matchesDomain(domain)
            }
        }
        Unit
    }

    private fun SessionCookie.key(): CookieKey = CookieKey(name, domain, path)

    private data class CookieKey(
        val name: String,
        val domain: String,
        val path: String,
    )

    private fun mapCookie(
        name: String,
        value: String,
        domain: String,
        path: String,
        expiresAtEpochMillis: Long?,
        secure: Long,
        httpOnly: Long,
    ): SessionCookie {
        return SessionCookie(
            name = name,
            value = value,
            domain = domain,
            path = path,
            expiresAtEpochMillis = expiresAtEpochMillis,
            secure = secure != 0L,
            httpOnly = httpOnly != 0L,
        )
    }
}
