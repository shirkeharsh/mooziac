package app.mooziac.core.playback

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessingPipeline
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.exoplayer.audio.SilenceSkippingAudioProcessor
import com.google.common.collect.ImmutableList
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.After
import org.junit.Assert.*
import org.junit.Test

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class EqualizerProcessorTest {
    private val processor = EqualizerProcessor()

    @After fun clearSettings() {
        LoungeLevel.listener = null
        EqSettings.enabled = false
        EqSettings.gains.fill(0f)
        EqSettings.preampDb = 0f
    }

    @Test fun pollingForOutputBeforeFirstSampleDoesNotInterruptPlayback() {
        val pipeline = AudioProcessingPipeline(
            ImmutableList.of(processor, SilenceSkippingAudioProcessor(), SonicAudioProcessor()),
        )
        repeat(2) {
            pipeline.reset()
            pipeline.configure(AudioFormat(44100, 2, C.ENCODING_PCM_16BIT))
            pipeline.flush()
            // DefaultAudioSink polls for pending output before queuing the first real buffer.
            assertFalse(pipeline.output.hasRemaining())
            assertFalse(pipeline.output.hasRemaining())
            assertFalse(pipeline.isEnded)

            val pcm = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
            pcm.putShort(1234).putShort(-5678).flip()
            pipeline.queueInput(pcm)
            assertFalse(pcm.hasRemaining())
            val output = pipeline.output
            assertEquals(1234, output.short.toInt())
            assertEquals(-5678, output.short.toInt())
            pipeline.queueEndOfStream()
            assertTrue(pipeline.isEnded)
        }
    }

    @Test fun flushAndResetBeforeFirstTrackAndBetweenTracks() {
        processor.flush()
        processor.reset()
        repeat(3) {
            processor.configure(AudioFormat(44100, 2, C.ENCODING_PCM_16BIT))
            processor.flush()
            val pcm = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
            pcm.putShort(1234).putShort(-5678).flip()
            processor.queueInput(pcm)
            assertFalse(pcm.hasRemaining())
            val out = processor.output
            assertEquals(1234, out.short.toInt())
            assertEquals(-5678, out.short.toInt())
            processor.reset()
            processor.reset()
        }
    }

    @Test fun loungeMeterCannotConsumeOrChangePcm() {
        for (encoding in listOf(C.ENCODING_PCM_FLOAT, C.ENCODING_PCM_16BIT)) {
            val level = LoungeLevel()
            LoungeLevel.listener = level
            processor.configure(AudioFormat(48000, 2, encoding))
            processor.flush()
            val pcm = ByteBuffer.allocateDirect(1028).order(ByteOrder.nativeOrder())
            pcm.putInt(0)
            repeat(256) {
                if (encoding == C.ENCODING_PCM_FLOAT) pcm.putFloat(0.2f)
                else pcm.putShort(12000).putShort(-2000)
            }
            pcm.flip()
            pcm.position(4)
            val original = pcm.asReadOnlyBuffer()
            level.sample(pcm, encoding == C.ENCODING_PCM_FLOAT)
            assertEquals(4, pcm.position())
            processor.queueInput(pcm)
            assertTrue(level.read() in 0.1f..1f)
            assertEquals(original, processor.output)
            processor.reset()
        }
    }

    @Test fun silentAndEmptyInputsDontTriggerTheLounge() {
        val meter = LoungeLevel()
        meter.sample(ByteBuffer.allocate(0), false)
        meter.sample(ByteBuffer.allocate(24), true)
        assertEquals(0f, meter.read(), 0f)
    }

    @Test fun unsupportedPcmBypassesEq() {
        processor.configure(AudioFormat(48000, 2, C.ENCODING_PCM_24BIT))
        assertFalse(processor.isActive)
    }

    @Test fun enabledFilterClearsHistoryOnFormatChange() {
        EqSettings.gains[5] = 6f
        EqSettings.enabled = true
        processor.configure(AudioFormat(48000, 1, C.ENCODING_PCM_FLOAT))
        processor.flush()
        val pcm = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        pcm.putFloat(0.5f).putFloat(0f).flip()
        processor.queueInput(pcm)
        val out = processor.output
        assertTrue(out.float > 0.5f)
        assertNotEquals(0f, out.float, 0f)

        processor.configure(AudioFormat(44100, 2, C.ENCODING_PCM_FLOAT))
        processor.flush()
        pcm.clear()
        pcm.putFloat(0f).putFloat(0f).flip()
        processor.queueInput(pcm)
        val silence = processor.output
        assertEquals(0f, silence.float, 0f)
        assertEquals(0f, silence.float, 0f)
    }
}
