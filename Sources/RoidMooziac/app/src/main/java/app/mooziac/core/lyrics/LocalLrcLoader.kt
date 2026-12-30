package app.mooziac.core.lyrics

import java.io.File

/** Loads sidecar `.lrc` synced lyrics stored beside local audio files. */
object LocalLrcLoader {
    fun loadSidecarLrc(audioPath: String?): String? {
        if (audioPath.isNullOrBlank()) return null
        val audioFile = File(audioPath)
        val parent = audioFile.parentFile ?: return null
        val stem = audioFile.nameWithoutExtension
        val candidate = listOf("$stem.lrc", "$stem.LRC")
            .map { File(parent, it) }
            .firstOrNull { it.isFile && it.canRead() }
            ?: return null
        return runCatching { candidate.readText(Charsets.UTF_8).takeIf { it.isNotBlank() } }.getOrNull()
    }
}
