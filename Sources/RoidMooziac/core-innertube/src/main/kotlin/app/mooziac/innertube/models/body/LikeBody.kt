package app.mooziac.innertube.models.body

import app.mooziac.innertube.models.Context
import kotlinx.serialization.Serializable

@Serializable
data class LikeBody(
    val context: Context,
    val target: Target,
) {
    @Serializable
    data class Target(val videoId: String? = null, val playlistId: String? = null) {
        init {
            require((videoId != null) xor (playlistId != null))
        }
    }
}
