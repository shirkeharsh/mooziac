package app.mooziac.core.youtube

// Previewing a card must never create a play or a watch in the user's library.
internal class PreviewHistory(saved: String? = null, private val persist: (String) -> Unit = {}) {
    private val ids = saved.orEmpty().lineSequence().filter { it.isNotBlank() }
        .toList().takeLast(LIMIT).toCollection(linkedSetOf())
    private var newest = ids.lastOrNull()

    operator fun contains(id: String) = id in ids
    fun snapshot(): Set<String> = ids.toSet()

    fun record(id: String) {
        if (id.isBlank() || id == newest) return
        ids.remove(id)
        ids.add(id)
        newest = id
        if (ids.size > LIMIT) ids.remove(ids.first())
        persist(ids.joinToString("\n"))
    }

    fun clear() {
        ids.clear()
        newest = null
        persist("")
    }

    companion object {
        const val LIMIT = 300
    }
}

// Freeze the ordering for a whole visit. As the user swipes, the saved history changes,
// but the previous and next cards stay put. Reuse the oldest picks only after fresh ones.
internal fun <T> freshFirst(items: List<T>, seen: Set<String>, id: (T) -> String): List<T> {
    val recency = seen.withIndex().associate { it.value to it.index }
    return items.sortedBy { recency[id(it)] ?: -1 }
}

internal fun <T> rotatingPick(items: List<T>, turn: Long): T? =
    if (items.isEmpty()) null else items[turn.mod(items.size)]

internal fun nextUnseenVideo(cards: List<HomeVideo>, current: Int, history: PreviewHistory): Int? =
    (current + 1..cards.lastIndex).firstOrNull { cards[it].video.id !in history }
