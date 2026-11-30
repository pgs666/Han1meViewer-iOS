package com.yenaly.han1meviewer.shared.parser

private const val BACKUP_MEDIA_CDN_HOST = "1497203185.rsc.cdn77.org"
private val MEDIA_CDN_AUTHORITY = Regex(
    """^(?:https?:)?//(vdownload\.hembed\.com)(?::[0-9]+)?(?:[/?#]|$)""",
    RegexOption.IGNORE_CASE,
)
private val MEDIA_CDN_HOST_IN_TEXT = Regex(
    """(https?:)?//vdownload\.hembed\.com(?=[:/?#]|$)""",
    RegexOption.IGNORE_CASE,
)

// Replace just the hostname, not occurrences in a path, signed query, or text.
internal fun String.withBackupMediaCdnHost(): String {
    val host = MEDIA_CDN_AUTHORITY.find(this)?.groups?.get(1) ?: return this
    return replaceRange(host.range, BACKUP_MEDIA_CDN_HOST)
}

// Used for JSON responses whose HTML fragments are parsed later (for example,
// comments and replies). The regex requires a URL authority boundary so a
// path, query value, or look-alike hostname is never changed.
internal fun String.replaceBackupMediaCdnHostsInText(): String =
    MEDIA_CDN_HOST_IN_TEXT.replace(this) { match ->
        "${match.groups[1]?.value.orEmpty()}//$BACKUP_MEDIA_CDN_HOST"
    }
