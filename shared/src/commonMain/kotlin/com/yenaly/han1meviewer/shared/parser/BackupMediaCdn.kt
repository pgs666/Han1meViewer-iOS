package com.yenaly.han1meviewer.shared.parser

private const val BACKUP_MEDIA_CDN_HOST = "1497203185.rsc.cdn77.org"
private val MEDIA_CDN_AUTHORITY = Regex(
    """^(?:https?:)?//(vdownload\.hembed\.com)(?::[0-9]+)?(?:[/?#]|$)""",
    RegexOption.IGNORE_CASE,
)
// Replace just the hostname, not occurrences in a path, signed query, or text.
// Callers that have already identified a media URL (for example, a script
// fallback) use this anchored form. HTML media attributes are rewritten after
// parsing so comment text and links are never treated as media URLs.
internal fun String.withBackupMediaCdnHost(): String {
    val host = MEDIA_CDN_AUTHORITY.find(this)?.groups?.get(1) ?: return this
    return replaceRange(host.range, BACKUP_MEDIA_CDN_HOST)
}
