package dz.school.admin

import android.app.Activity
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.nio.ByteBuffer

/**
 * فيديو المساعدة من بعيد بمرمِّز الجهاز نفسه (MediaCodec) بلا أي مكتبة: عند صاحب المدرسة يضغط صور التطبيق التي يرسلها
 * Dart (لا تصوير لشاشة الهاتف ولا إذن له)، وعند المطوّر يعرضها. أي خطأ يعود إلى Dart فيكمل بصور JPEG.
 */
class RemoteHelpVideo(
    private val activity: Activity,
    private val textures: TextureRegistry,
) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())

    // الترميز والفك خارج خيط الواجهة؛ وكلاهما لا يُلمس إلا من هذا الخيط.
    private val thread = HandlerThread("remote-help").apply { start() }
    private val worker = Handler(thread.looper)
    private var encoder: Encoder? = null
    private var decoder: Decoder? = null
    private var producer: TextureRegistry.SurfaceProducer? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "awake" -> {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) activity.window.addFlags(flag) else activity.window.clearFlags(flag)
                result.success(null)
            }
            "encode" -> run(result) {
                val width = call.argument<Int>("width")!!
                val height = call.argument<Int>("height")!!
                var current = encoder
                if (current == null || current.width != width || current.height != height) {
                    closeEncoder()
                    current = Encoder(width, height, call.argument<Int>("bitrate")!!)
                    encoder = current
                }
                current.encode(call.argument<ByteArray>("rgba")!!, call.argument<Boolean>("key") == true)
            }
            "encoderClose" -> run(result) { closeEncoder() }
            "decoderOpen" -> openDecoder(call, result)
            "decode" -> run(result) {
                val current = decoder ?: error("لا فاكّ مفتوح")
                current.decode(call.argument<ByteArray>("data")!!)
                worker.postDelayed({ if (decoder === current) runCatching { current.show() } }, LATE_FRAME_MS)
            }
            "decoderClose" -> {
                val old = producer
                producer = null
                run(result) { closeDecoder() }
                worker.post { main.post { old?.release() } }
            }
            else -> result.notImplemented()
        }
    }

    /** الواجهة أُغلقت: لا يبقى مرمِّز مفتوح، فعددها في الجهاز محدود. */
    fun release() {
        worker.post {
            closeEncoder()
            closeDecoder()
            thread.quitSafely()
        }
        producer?.release()
        producer = null
    }

    private fun run(result: MethodChannel.Result, action: () -> Any?) {
        worker.post {
            val answer = runCatching(action)
            main.post {
                answer.fold(
                    { result.success(if (it is Unit) null else it) },
                    { result.error("video", it.javaClass.simpleName + ": " + it.message, null) },
                )
            }
        }
    }

    private fun openDecoder(call: MethodCall, result: MethodChannel.Result) {
        val width = call.argument<Int>("width")!!
        val height = call.argument<Int>("height")!!
        // سطح العرض يُنشأ على خيط الواجهة.
        producer?.release()
        val target = textures.createSurfaceProducer()
        producer = target
        target.setSize(width, height)
        val surface = target.surface
        run(result) {
            closeDecoder()
            decoder = Decoder(
                width,
                height,
                call.argument<ByteArray>("sps")!!,
                call.argument<ByteArray>("pps")!!,
                surface,
            )
            target.id()
        }
    }

    private fun closeEncoder() {
        encoder?.close()
        encoder = null
    }

    private fun closeDecoder() {
        decoder?.close()
        decoder = null
    }

    private class Encoder(val width: Int, val height: Int, bitrate: Int) {
        private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        private val info = MediaCodec.BufferInfo()
        private val startedAt = System.nanoTime()
        private val luma = ByteArray(width)

        /** SPS وPPS: تُلصق قبل كل صورة كاملة، فيبدأ منها المطوّر متى وصل. */
        private var header = ByteArray(0)

        init {
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setInteger(
                    MediaFormat.KEY_COLOR_FORMAT,
                    MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
                )
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, FRAME_RATE)
                // الصورة الكاملة بالطلب وحده: هي الأثقل.
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 3600)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) setInteger(MediaFormat.KEY_LATENCY, 1)
            }
            try {
                codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                codec.start()
            } catch (error: Exception) {
                codec.release()
                throw error
            }
        }

        fun encode(rgba: ByteArray, key: Boolean): List<Map<String, Any>> {
            if (key) {
                codec.setParameters(Bundle().apply { putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0) })
            }
            val index = codec.dequeueInputBuffer(WAIT_INPUT_US)
            if (index >= 0) {
                fill(codec.getInputImage(index) ?: error("لا صورة إدخال"), rgba)
                val at = (System.nanoTime() - startedAt) / 1000
                codec.queueInputBuffer(index, 0, width * height * 3 / 2, at, 0)
            }
            val pictures = mutableListOf<Map<String, Any>>()
            var wait = WAIT_OUTPUT_US
            while (true) {
                val out = codec.dequeueOutputBuffer(info, wait)
                if (out == MediaCodec.INFO_TRY_AGAIN_LATER) break
                if (out < 0) continue
                val buffer = codec.getOutputBuffer(out)!!
                buffer.position(info.offset).limit(info.offset + info.size)
                val bytes = ByteArray(info.size)
                buffer.get(bytes)
                codec.releaseOutputBuffer(out, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                    header = bytes
                    continue
                }
                if (bytes.isEmpty()) continue
                val full = info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0
                pictures += mapOf("data" to if (full) header + bytes else bytes, "key" to full)
                wait = 0
            }
            return pictures
        }

        /** RGBA إلى YUV 4:2:0 (BT.601)، بأي ترتيب يريده مرمِّز هذا الجهاز. */
        private fun fill(image: Image, rgba: ByteArray) {
            val (yPlane, uPlane, vPlane) = image.planes
            val y = yPlane.buffer
            val u = uPlane.buffer
            val v = vPlane.buffer
            for (row in 0 until height) {
                var at = row * width * 4
                for (column in 0 until width) {
                    val r = rgba[at].toInt() and 0xff
                    val g = rgba[at + 1].toInt() and 0xff
                    val b = rgba[at + 2].toInt() and 0xff
                    luma[column] = (((66 * r + 129 * g + 25 * b + 128) shr 8) + 16).toByte()
                    at += 4
                }
                y.position(row * yPlane.rowStride)
                y.put(luma, 0, width)
            }
            for (row in 0 until height / 2) {
                var at = row * 2 * width * 4
                val uRow = row * uPlane.rowStride
                val vRow = row * vPlane.rowStride
                for (column in 0 until width / 2) {
                    val r = rgba[at].toInt() and 0xff
                    val g = rgba[at + 1].toInt() and 0xff
                    val b = rgba[at + 2].toInt() and 0xff
                    u.put(
                        uRow + column * uPlane.pixelStride,
                        (((-38 * r - 74 * g + 112 * b + 128) shr 8) + 128).toByte(),
                    )
                    v.put(
                        vRow + column * vPlane.pixelStride,
                        (((112 * r - 94 * g - 18 * b + 128) shr 8) + 128).toByte(),
                    )
                    at += 8
                }
            }
        }

        fun close() {
            runCatching { codec.stop() }
            codec.release()
        }
    }

    private class Decoder(width: Int, height: Int, sps: ByteArray, pps: ByteArray, surface: android.view.Surface) {
        private val codec = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        private val info = MediaCodec.BufferInfo()
        private val startedAt = System.nanoTime()

        init {
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setByteBuffer("csd-0", ByteBuffer.wrap(sps))
                setByteBuffer("csd-1", ByteBuffer.wrap(pps))
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
            try {
                codec.configure(format, surface, null, 0)
                codec.start()
            } catch (error: Exception) {
                codec.release()
                throw error
            }
        }

        fun decode(data: ByteArray) {
            val index = codec.dequeueInputBuffer(WAIT_INPUT_US)
            // كل صورة تُبنى على ما قبلها: إسقاط واحدة يفسد الباقي، فنطلب صورة كاملة.
            check(index >= 0) { "فاكّ الفيديو لا يلحق" }
            codec.getInputBuffer(index)!!.apply {
                clear()
                put(data)
            }
            codec.queueInputBuffer(index, 0, data.size, (System.nanoTime() - startedAt) / 1000, 0)
            show(WAIT_OUTPUT_US)
        }

        fun show(firstWait: Long = 0) {
            var wait = firstWait
            while (true) {
                val out = codec.dequeueOutputBuffer(info, wait)
                if (out == MediaCodec.INFO_TRY_AGAIN_LATER) return
                if (out >= 0) {
                    codec.releaseOutputBuffer(out, true)
                    wait = 0
                }
            }
        }

        fun close() {
            runCatching { codec.stop() }
            codec.release()
        }
    }

    companion object {
        const val CHANNEL_NAME = "dz.school.admin/remote_help"
        private const val FRAME_RATE = 12
        private const val WAIT_INPUT_US = 200_000L
        private const val WAIT_OUTPUT_US = 40_000L

        /** صورة بقيت داخل الفاكّ بعد آخر ما وصل: تُعرض بعد هذه المدة بدل انتظار ما يليها. */
        private const val LATE_FRAME_MS = 80L
    }
}
