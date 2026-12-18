package app.mooziac.innertube

import app.mooziac.innertube.models.body.LikeBody
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test

class RatingRequestTest {
    private val json = Json { explicitNulls = false; encodeDefaults = true }

    @Test fun targetsHaveExactlyOneIdAndNoSerializationMetadata() {
        fun encode(target: LikeBody.Target) = json.encodeToString(LikeBody.Target.serializer(), target)
        assertEquals("""{"videoId":"song"}""", encode(LikeBody.Target(videoId = "song")))
        assertEquals("""{"playlistId":"list"}""", encode(LikeBody.Target(playlistId = "list")))
        assertTrue(runCatching { LikeBody.Target("song", "list") }.isFailure)
    }

    @Test fun readsTheSameLoginVariantsAsTheSignInScreen() {
        assertNull(sessionSigningValue("OTHER_SAPISID=fake"))
        assertEquals("first", sessionSigningValue("SAPISID=first; __Secure-3PAPISID=second"))
        assertEquals("second", sessionSigningValue("other=value;__Secure-3PAPISID=second"))
        assertEquals("third", sessionSigningValue("__Secure-1PAPISID=third"))
    }

    @Test fun rejectsErrorsAndSignedOutResponsesEvenWithHttpSuccess() {
        fun check(body: String) = runCatching { checkRatingResponse(json.parseToJsonElement(body).jsonObject) }
        assertTrue(check("""{"responseContext":{},"actions":[]}""").isSuccess)
        assertTrue(check("""{"status":"STATUS_FAILED"}""").isFailure)
        assertTrue(check("""{"error":{"message":"Refused"}}""").isFailure)
        assertTrue(check("""{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}}}""").isFailure)
        assertTrue(check("{}").isFailure)
    }
}
