package app.mooziac.core.cast

import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.BufferedOutputStream
import java.io.File
import java.io.RandomAccessFile
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Lightweight local LAN HTTP Range proxy so Chromecast devices can stream resolved
 * audio/video URLs (with custom headers) or local files directly over Wi-Fi.
 */
object CastStreamProxy {
    private val http = OkHttpClient.Builder()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    private val pool = Executors.newCachedThreadPool()
    private var server: ServerSocket? = null
    private var token: String = UUID.randomUUID().toString()
    private var targetUrl: String? = null
    private var targetHeaders: Map<String, String> = emptyMap()
    private var targetFile: File? = null
    private var targetMime: String = "audio/mp4"

    @Synchronized
    fun ensureStarted(): Int {
        server?.takeIf { !it.isClosed }?.let { return it.localPort }
        val ss = ServerSocket(0)
        server = ss
        pool.execute {
            while (!ss.isClosed) {
                val client = runCatching { ss.accept() }.getOrNull() ?: break
                pool.execute { handle(client) }
            }
        }
        return ss.localPort
    }

    fun hostUrl(remoteUrl: String, headers: Map<String, String>, mimeType: String): String {
        val port = ensureStarted()
        token = UUID.randomUUID().toString()
        targetUrl = remoteUrl
        targetHeaders = headers
        targetFile = null
        targetMime = mimeType.substringBefore(';').ifBlank { "audio/mp4" }
        return "http://${localLanIp()}:$port/cast/$token"
    }

    fun hostFile(file: File, mimeType: String): String {
        val port = ensureStarted()
        token = UUID.randomUUID().toString()
        targetUrl = null
        targetHeaders = emptyMap()
        targetFile = file
        targetMime = mimeType.substringBefore(';').ifBlank { "audio/mpeg" }
        return "http://${localLanIp()}:$port/cast/$token"
    }

    private fun handle(socket: Socket) {
        socket.use { s ->
            val reader = s.getInputStream().bufferedReader(Charsets.US_ASCII)
            val requestLine = reader.readLine() ?: return
            val parts = requestLine.split(" ")
            val path = parts.getOrNull(1).orEmpty()
            if (!path.startsWith("/cast/$token")) {
                writeStatus(s, "404 Not Found")
                return
            }
            var rangeHeader: String? = null
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isEmpty()) break
                if (line.startsWith("Range:", ignoreCase = true)) {
                    rangeHeader = line.substringAfter(':').trim()
                }
            }
            val file = targetFile
            if (file != null && file.exists()) {
                serveFile(s, file, rangeHeader)
                return
            }
            val remote = targetUrl ?: run {
                writeStatus(s, "404 Not Found")
                return
            }
            serveRemote(s, remote, targetHeaders, rangeHeader)
        }
    }

    private fun serveFile(socket: Socket, file: File, rangeHeader: String?) {
        val total = file.length()
        val (start, end, partial) = parseRange(rangeHeader, total)
        val len = (end - start + 1).coerceAtLeast(0)
        val out = BufferedOutputStream(socket.getOutputStream())
        val status = if (partial) "HTTP/1.1 206 Partial Content" else "HTTP/1.1 200 OK"
        out.write("$status\r\n".toByteArray())
        out.write("Content-Type: $targetMime\r\n".toByteArray())
        out.write("Accept-Ranges: bytes\r\n".toByteArray())
        out.write("Content-Length: $len\r\n".toByteArray())
        if (partial) out.write("Content-Range: bytes $start-$end/$total\r\n".toByteArray())
        out.write("Connection: close\r\n\r\n".toByteArray())
        RandomAccessFile(file, "r").use { raf ->
            raf.seek(start)
            val buf = ByteArray(64 * 1024)
            var remaining = len
            while (remaining > 0) {
                val read = raf.read(buf, 0, minOf(buf.size.toLong(), remaining).toInt())
                if (read <= 0) break
                out.write(buf, 0, read)
                remaining -= read
            }
        }
        out.flush()
    }

    private fun serveRemote(socket: Socket, url: String, headers: Map<String, String>, rangeHeader: String?) {
        val rb = Request.Builder().url(url)
        headers.forEach { (k, v) -> rb.header(k, v) }
        if (!rangeHeader.isNullOrBlank()) rb.header("Range", rangeHeader)
        runCatching {
            http.newCall(rb.build()).execute().use { resp ->
                val out = BufferedOutputStream(socket.getOutputStream())
                val status = if (resp.code == 206) "HTTP/1.1 206 Partial Content" else "HTTP/1.1 200 OK"
                out.write("$status\r\n".toByteArray())
                val ct = resp.header("Content-Type") ?: targetMime
                out.write("Content-Type: $ct\r\n".toByteArray())
                out.write("Accept-Ranges: bytes\r\n".toByteArray())
                resp.header("Content-Length")?.let { out.write("Content-Length: $it\r\n".toByteArray()) }
                resp.header("Content-Range")?.let { out.write("Content-Range: $it\r\n".toByteArray()) }
                out.write("Connection: close\r\n\r\n".toByteArray())
                resp.body.byteStream().use { input ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        out.write(buf, 0, n)
                    }
                }
                out.flush()
            }
        }
    }

    private fun parseRange(header: String?, total: Long): Triple<Long, Long, Boolean> {
        if (header.isNullOrBlank() || !header.startsWith("bytes=")) {
            return Triple(0L, (total - 1).coerceAtLeast(0L), false)
        }
        val spec = header.removePrefix("bytes=").substringBefore(',').trim()
        val sStr = spec.substringBefore('-')
        val eStr = spec.substringAfter('-')
        val start = sStr.toLongOrNull() ?: 0L
        val end = (eStr.toLongOrNull() ?: (total - 1)).coerceAtMost((total - 1).coerceAtLeast(0L))
        return Triple(start.coerceIn(0L, end), end, true)
    }

    private fun writeStatus(socket: Socket, status: String) {
        runCatching {
            socket.getOutputStream().write("HTTP/1.1 $status\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
            socket.getOutputStream().flush()
        }
    }

    fun localLanIp(): String {
        runCatching {
            val ifaces = NetworkInterface.getNetworkInterfaces()
            while (ifaces.hasMoreElements()) {
                val iface = ifaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                val addrs = iface.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        return addr.hostAddress.orEmpty()
                    }
                }
            }
        }
        return "127.0.0.1"
    }
}
