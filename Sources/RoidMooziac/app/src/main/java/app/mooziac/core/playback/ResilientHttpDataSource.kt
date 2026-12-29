package app.mooziac.core.playback

import android.net.Uri
import android.os.SystemClock
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.net.SocketTimeoutException

/** Thrown immediately when an HTTP server refuses or ignores a Range request past its first chunk. */
class RangeIgnoredException(message: String) : IOException(message)

/**
 * Direct progressive HTTP DataSource for external lossless/addon audio streams.
 * Bypasses SimpleCache's 5 MiB fragment sink and ChunkedDataSource so Hi-Res FLAC
 * files stream straight from OkHttp over HTTP/1.1 with automatic Range resume on
 * partial 206 windows, premature EOF, or mid-stream network drops.
 */
@UnstableApi
class ResilientHttpDataSource(
    private val client: OkHttpClient,
) : BaseDataSource(/* isNetwork = */ true) {

    private var baseSpec: DataSpec? = null
    private var currentResponse: Response? = null
    private var inputStream: InputStream? = null
    private var resolvedUrl: String? = null
    private var lastResponseHeaders: Map<String, List<String>> = emptyMap()
    private var lastStatusCode: Int = 0
    private var openStartMs: Long = 0L

    private var position: Long = 0L
    private var requestedEnd: Long = C.LENGTH_UNSET.toLong()
    private var totalLength: Long = C.LENGTH_UNSET.toLong()
    private var chunkEnd: Long = C.LENGTH_UNSET.toLong()
    private var totalBytesRead: Long = 0L
    private var windowResumes: Int = 0
    private var consecutiveErrors: Int = 0
    private var consecutiveZeroAdvances: Int = 0
    private var fellBackToBaseUrl: Boolean = false
    private var transferActive: Boolean = false
    private var closed: Boolean = false

    override fun open(dataSpec: DataSpec): Long {
        baseSpec = dataSpec
        closed = false
        transferActive = false
        position = dataSpec.position
        requestedEnd = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            dataSpec.position + dataSpec.length
        } else {
            C.LENGTH_UNSET.toLong()
        }
        totalLength = C.LENGTH_UNSET.toLong()
        chunkEnd = C.LENGTH_UNSET.toLong()
        totalBytesRead = 0L
        windowResumes = 0
        consecutiveErrors = 0
        consecutiveZeroAdvances = 0
        fellBackToBaseUrl = false
        resolvedUrl = dataSpec.uri.toString()
        openStartMs = SystemClock.elapsedRealtime()

        transferInitializing(dataSpec)
        val ok = try {
            openAttempt(dataSpec, targetUrl = dataSpec.uri.toString(), isResume = false)
        } catch (e: Exception) {
            val host = dataSpec.uri.host.orEmpty()
            Log.w(TAG, "open-fail host=$host pos=$position reqEnd=$requestedEnd err=${e.javaClass.simpleName}: ${e.message}")
            closeCurrentResponse()
            throw e
        }
        if (!ok) {
            return 0L
        }
        transferStarted(dataSpec)
        transferActive = true

        return when {
            requestedEnd != C.LENGTH_UNSET.toLong() -> (requestedEnd - position).coerceAtLeast(0L)
            totalLength >= 0L -> (totalLength - position).coerceAtLeast(0L)
            else -> C.LENGTH_UNSET.toLong()
        }
    }

    /**
     * Opens a single HTTP request starting at [position].
     * Returns false only for a clean 416 Range Not Satisfiable on a resume attempt (meaning true EOF).
     */
    private fun openAttempt(dataSpec: DataSpec, targetUrl: String, isResume: Boolean): Boolean {
        closeCurrentResponse()

        val reqBuilder = Request.Builder()
            .url(targetUrl)
            .header("Accept-Encoding", "identity")
            .get()

        dataSpec.httpRequestHeaders.forEach { (k, v) ->
            if (!k.equals("Range", ignoreCase = true) && !k.equals("Accept-Encoding", ignoreCase = true)) {
                reqBuilder.header(k, v)
            }
        }

        val reqEndByte = when {
            requestedEnd != C.LENGTH_UNSET.toLong() -> (requestedEnd - 1L).coerceAtLeast(position)
            totalLength > 0L -> minOf(blockAlignedEnd(position), totalLength - 1L)
            else -> blockAlignedEnd(position)
        }
        val rangeHeader = "bytes=$position-$reqEndByte"
        reqBuilder.header("Range", rangeHeader)

        var resp = client.newCall(reqBuilder.build()).execute()
        var backpressureRetries = 0
        while ((resp.code == 429 || resp.code == 503) && backpressureRetries < 3 && !closed && !Thread.currentThread().isInterrupted) {
            val hostTmp = resp.request.url.host
            val codeTmp = resp.code
            resp.close()
            backpressureRetries += 1
            Log.w(TAG, "backpressure host=$hostTmp code=$codeTmp pos=$position retry=$backpressureRetries")
            sleepInterruptibly(350L * backpressureRetries)
            resp = client.newCall(reqBuilder.build()).execute()
        }
        val code = resp.code
        val headers = resp.headers.toMultimap()
        val host = resp.request.url.host

        if (code == 416 && isResume) {
            val contentRange = resp.header("Content-Range")
            parseContentRangeTotal(contentRange)?.let { total ->
                totalLength = total
                if (total > 0L) AudioPipelineState.inputFileSizeBytes = total
            }
            Log.i(TAG, "eof-416 host=$host pos=$position total=$totalLength crange=$contentRange")
            resp.close()
            return false
        }

        if (code !in 200..299) {
            val msg = resp.message
            resp.close()
            if (isResume && !fellBackToBaseUrl && targetUrl != dataSpec.uri.toString() && code in setOf(401, 403, 404, 410)) {
                fellBackToBaseUrl = true
                Log.w(TAG, "resume-reopen-base host=$host code=$code pos=$position")
                return openAttempt(dataSpec, dataSpec.uri.toString(), isResume = true)
            }
            throw HttpDataSource.InvalidResponseCodeException(
                code,
                msg,
                /* cause = */ null,
                headers,
                dataSpec,
                /* responseBody = */ ByteArray(0),
            )
        }

        if (code == 200 && position > 0L) {
            resp.close()
            throw RangeIgnoredException("Server ignored Range header at offset $position (returned HTTP 200)")
        }

        val contentRange = resp.header("Content-Range")
        val contentLength = resp.header("Content-Length")?.toLongOrNull() ?: -1L
        val acceptRanges = resp.header("Accept-Ranges")
        val transferEncoding = resp.header("Transfer-Encoding")
        val contentType = resp.header("Content-Type")

        var stream = resp.body.byteStream()
        var skippedPrefix = 0L

        if (code == 206) {
            val parsed = parseContentRange(contentRange)
            if (parsed != null && parsed.total >= 0L) {
                totalLength = parsed.total
                if (parsed.total > 0L) AudioPipelineState.inputFileSizeBytes = parsed.total
            }
            if (parsed != null && parsed.start != position) {
                if (parsed.start > position || (parsed.end >= 0L && parsed.end + 1L <= position)) {
                    runCatching { stream.close() }
                    resp.close()
                    throw RangeIgnoredException("Content-Range mismatch: sent=$rangeHeader got=$contentRange total=$totalLength")
                }
                // Server snapped Range start down (e.g. to a 4 MiB block boundary or byte 0):
                // discard the leading bytes so ExoPlayer receives the exact requested offset.
                val toSkip = position - parsed.start
                try {
                    skipExact(stream, toSkip)
                } catch (e: IOException) {
                    runCatching { stream.close() }
                    resp.close()
                    throw e
                }
                skippedPrefix = toSkip
            }
            chunkEnd = when {
                parsed != null && parsed.end >= 0L -> parsed.end + 1L
                contentLength >= 0L -> (parsed?.start ?: position) + contentLength
                else -> C.LENGTH_UNSET.toLong()
            }
        } else {
            // HTTP 200 starting at offset 0
            if (contentLength >= 0L) {
                totalLength = contentLength
                chunkEnd = contentLength
                if (contentLength > 0L) AudioPipelineState.inputFileSizeBytes = contentLength
            } else {
                chunkEnd = C.LENGTH_UNSET.toLong()
            }
        }

        currentResponse = resp
        inputStream = stream
        resolvedUrl = resp.request.url.toString()
        lastResponseHeaders = headers
        lastStatusCode = code

        Log.i(
            TAG,
            "open host=$host code=$code sent=$rangeHeader pos=$position skip=$skippedPrefix " +
                "clen=$contentLength crange=$contentRange aranges=$acceptRanges te=$transferEncoding " +
                "ctype=$contentType total=$totalLength resume=$isResume",
        )
        return true
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        val spec = baseSpec ?: return C.RESULT_END_OF_INPUT

        while (true) {
            if (closed) return C.RESULT_END_OF_INPUT
            if (requestedEnd != C.LENGTH_UNSET.toLong() && position >= requestedEnd) {
                logComplete("req-end")
                return C.RESULT_END_OF_INPUT
            }
            if (totalLength >= 0L && position >= totalLength) {
                logComplete("total-end")
                return C.RESULT_END_OF_INPUT
            }

            val stream = inputStream
            if (stream == null) {
                if (!tryResume(spec, reason = "null-stream", immediate = false)) {
                    return C.RESULT_END_OF_INPUT
                }
                continue
            }

            val maxToRead = if (requestedEnd != C.LENGTH_UNSET.toLong()) {
                minOf(length.toLong(), (requestedEnd - position).coerceAtLeast(0L)).toInt()
            } else {
                length
            }
            if (maxToRead <= 0) return C.RESULT_END_OF_INPUT

            val readResult = try {
                stream.read(buffer, offset, maxToRead)
            } catch (e: IOException) {
                val isCancelInterrupt = e is InterruptedIOException && e !is SocketTimeoutException
                if (closed || isCancelInterrupt || Thread.currentThread().isInterrupted) {
                    throw e
                }
                val host = runCatching { Uri.parse(resolvedUrl).host }.getOrNull().orEmpty()
                val canResume = position > 0L && consecutiveErrors < MAX_ERROR_RETRIES &&
                    (totalLength < 0L || position < totalLength)
                if (!canResume) {
                    Log.w(TAG, "read-fail-fatal host=$host pos=$position total=$totalLength err=${e.javaClass.simpleName}: ${e.message}")
                    throw e
                }
                consecutiveErrors += 1
                Log.w(TAG, "retry-io host=$host pos=$position total=$totalLength attempt=$consecutiveErrors err=${e.javaClass.simpleName}: ${e.message}")
                sleepInterruptibly(minOf(250L * consecutiveErrors, 1_500L))
                val reopened = try {
                    openAttempt(spec, targetUrl = resolvedUrl ?: spec.uri.toString(), isResume = true)
                } catch (reopenErr: IOException) {
                    if (closed || Thread.currentThread().isInterrupted) throw reopenErr
                    if (consecutiveErrors >= MAX_ERROR_RETRIES) throw e
                    continue
                }
                if (!reopened) return C.RESULT_END_OF_INPUT
                continue
            }

            if (readResult > 0) {
                position += readResult
                totalBytesRead += readResult
                consecutiveErrors = 0
                consecutiveZeroAdvances = 0
                bytesTransferred(readResult)
                return readResult
            }

            // readResult == -1 (EOF on current HTTP response)
            if (requestedEnd != C.LENGTH_UNSET.toLong() && position >= requestedEnd) {
                logComplete("eof-req-end")
                return C.RESULT_END_OF_INPUT
            }
            if (totalLength >= 0L && position < totalLength) {
                val cleanWindowCap = lastStatusCode == 206 && chunkEnd >= 0L && position >= chunkEnd
                if (!tryResume(spec, reason = if (cleanWindowCap) "206-window" else "early-eof", immediate = cleanWindowCap)) {
                    logComplete("resume-exhausted")
                    return C.RESULT_END_OF_INPUT
                }
                continue
            }
            logComplete(if (totalLength >= 0L) "eof-total" else "eof-unknown")
            return C.RESULT_END_OF_INPUT
        }
    }

    private fun tryResume(spec: DataSpec, reason: String, immediate: Boolean): Boolean {
        val host = runCatching { Uri.parse(resolvedUrl).host }.getOrNull().orEmpty()
        if (windowResumes >= MAX_WINDOW_RESUMES) {
            Log.w(TAG, "resume-cap host=$host pos=$position total=$totalLength resumes=$windowResumes")
            return false
        }
        val prevPos = position
        if (!immediate) {
            if (consecutiveErrors >= MAX_ERROR_RETRIES) return false
            consecutiveErrors += 1
            Log.w(TAG, "resume-$reason host=$host code=$lastStatusCode pos=$position windowEnd=$chunkEnd total=$totalLength attempt=$consecutiveErrors")
            sleepInterruptibly(minOf(200L * consecutiveErrors, 1_200L))
        } else {
            Log.i(TAG, "resume-$reason host=$host pos=$position total=$totalLength resume=#${windowResumes + 1}")
        }
        windowResumes += 1

        val reopened = try {
            openAttempt(spec, targetUrl = resolvedUrl ?: spec.uri.toString(), isResume = true)
        } catch (e: RangeIgnoredException) {
            throw e
        } catch (e: IOException) {
            if (closed || Thread.currentThread().isInterrupted) throw e
            consecutiveErrors += 1
            Log.w(TAG, "resume-open-fail host=$host pos=$position attempt=$consecutiveErrors err=${e.javaClass.simpleName}: ${e.message}")
            if (consecutiveErrors >= MAX_ERROR_RETRIES) throw e
            sleepInterruptibly(minOf(250L * consecutiveErrors, 1_500L))
            return true
        }
        if (!reopened) return false
        if (position == prevPos && chunkEnd >= 0L && chunkEnd <= prevPos) {
            consecutiveZeroAdvances += 1
            if (consecutiveZeroAdvances >= MAX_ZERO_ADVANCES) return false
        }
        return true
    }

    private fun logComplete(reason: String) {
        val host = runCatching { Uri.parse(resolvedUrl).host }.getOrNull().orEmpty()
        val elapsed = SystemClock.elapsedRealtime() - openStartMs
        Log.i(TAG, "eof($reason) host=$host code=$lastStatusCode pos=$position total=$totalLength read=$totalBytesRead resumes=$windowResumes elapsed=${elapsed}ms")
    }

    private fun sleepInterruptibly(ms: Long) {
        try {
            Thread.sleep(ms)
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            throw InterruptedIOException("Interrupted during stream resume")
        }
    }

    private fun closeCurrentResponse() {
        runCatching { inputStream?.close() }
        runCatching { currentResponse?.close() }
        inputStream = null
        currentResponse = null
    }

    override fun getUri(): Uri? = resolvedUrl?.let(Uri::parse) ?: baseSpec?.uri

    override fun getResponseHeaders(): Map<String, List<String>> = lastResponseHeaders

    override fun close() {
        closed = true
        closeCurrentResponse()
        baseSpec = null
        if (transferActive) {
            transferActive = false
            transferEnded()
        }
    }

    class Factory(private val client: OkHttpClient) : DataSource.Factory {
        override fun createDataSource(): DataSource = ResilientHttpDataSource(client)
    }

    private data class ParsedRange(val start: Long, val end: Long, val total: Long)

    private companion object {
        const val TAG = "MooziacAudio"
        const val WINDOW_BYTES = 4L * 1024L * 1024L
        const val MAX_WINDOW_RESUMES = 250
        const val MAX_ERROR_RETRIES = 6
        const val MAX_ZERO_ADVANCES = 3

        fun blockAlignedEnd(pos: Long): Long = (((pos / WINDOW_BYTES) + 1L) * WINDOW_BYTES) - 1L

        fun skipExact(stream: InputStream, bytesToSkip: Long) {
            var remaining = bytesToSkip
            val scratch = ByteArray(16 * 1024)
            while (remaining > 0L) {
                if (Thread.currentThread().isInterrupted) {
                    throw InterruptedIOException("Interrupted while skipping range prefix")
                }
                val read = stream.read(scratch, 0, minOf(scratch.size.toLong(), remaining).toInt())
                if (read < 0) {
                    throw IOException("Unexpected EOF while skipping range prefix ($remaining of $bytesToSkip left)")
                }
                remaining -= read
            }
        }

        val CONTENT_RANGE_REGEX = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""", RegexOption.IGNORE_CASE)
        val CONTENT_RANGE_TOTAL_REGEX = Regex("""bytes\s+\*/(\d+)""", RegexOption.IGNORE_CASE)

        fun parseContentRange(header: String?): ParsedRange? {
            if (header.isNullOrBlank()) return null
            val m = CONTENT_RANGE_REGEX.find(header) ?: return null
            val start = m.groupValues[1].toLongOrNull() ?: return null
            val end = m.groupValues[2].toLongOrNull() ?: return null
            val totalStr = m.groupValues[3]
            val total = if (totalStr == "*") -1L else totalStr.toLongOrNull() ?: -1L
            return ParsedRange(start, end, total)
        }

        fun parseContentRangeTotal(header: String?): Long? {
            if (header.isNullOrBlank()) return null
            CONTENT_RANGE_TOTAL_REGEX.find(header)?.groupValues?.getOrNull(1)?.toLongOrNull()?.let { return it }
            return parseContentRange(header)?.total?.takeIf { it >= 0L }
        }
    }
}
