package com.viper.translator

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterFragmentActivity() {
    private val methodChannelName = "viper/audio_capture"
    private val eventChannelName = "viper/audio_events"

    private var eventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val isRunning = AtomicBoolean(false)

    private var pendingMode: String = "mic"
    private var mediaProjection: MediaProjection? = null
    private var captureThread: Thread? = null

    private val projectionLauncher =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
            if (result.resultCode == Activity.RESULT_OK && result.data != null) {
                val mpManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                mediaProjection = mpManager.getMediaProjection(result.resultCode, result.data!!)
                startAudioWorkers(pendingMode)
            } else {
                sendEvent(mapOf("type" to "error", "message" to "تم إلغاء إذن التقاط صوت النظام"))
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, eventChannelName).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            }
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, methodChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "startCapture" -> {
                    val mode = call.argument<String>("mode") ?: "mic"
                    pendingMode = mode
                    stopCaptureInternal()

                    if (mode == "system" || mode == "both") {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.error("UNSUPPORTED", "التقاط صوت النظام يتطلب Android 10 فأحدث", null)
                            return@setMethodCallHandler
                        }
                        val mpManager = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        projectionLauncher.launch(mpManager.createScreenCaptureIntent())
                        result.success(true)
                    } else {
                        startAudioWorkers("mic")
                        result.success(true)
                    }
                }
                "stopCapture" -> {
                    stopCaptureInternal()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun startAudioWorkers(mode: String) {
        isRunning.set(true)
        sendEvent(mapOf("type" to "status", "message" to "بدء التقاط الصوت..."))

        captureThread = Thread {
            val sampleRate = 16000
            val channelConfig = AudioFormat.CHANNEL_IN_MONO
            val audioFormat = AudioFormat.ENCODING_PCM_16BIT
            val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelConfig, audioFormat).coerceAtLeast(4096)

            var micRecord: AudioRecord? = null
            var sysRecord: AudioRecord? = null

            try {
                if (mode == "mic" || mode == "both") {
                    micRecord = AudioRecord(
                        MediaRecorder.AudioSource.MIC,
                        sampleRate,
                        channelConfig,
                        audioFormat,
                        minBuf * 2
                    )
                    if (micRecord.state == AudioRecord.STATE_INITIALIZED) {
                        micRecord.startRecording()
                    } else {
                        micRecord.release()
                        micRecord = null
                    }
                }

                if ((mode == "system" || mode == "both") && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && mediaProjection != null) {
                    val config = AudioPlaybackCaptureConfiguration.Builder(mediaProjection!!)
                        .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                        .addMatchingUsage(AudioAttributes.USAGE_GAME)
                        .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                        .build()

                    val format = AudioFormat.Builder()
                        .setEncoding(audioFormat)
                        .setSampleRate(sampleRate)
                        .setChannelMask(channelConfig)
                        .build()

                    sysRecord = AudioRecord.Builder()
                        .setAudioFormat(format)
                        .setBufferSizeInBytes(minBuf * 2)
                        .setAudioPlaybackCaptureConfig(config)
                        .build()

                    if (sysRecord.state == AudioRecord.STATE_INITIALIZED) {
                        sysRecord.startRecording()
                    } else {
                        sysRecord.release()
                        sysRecord = null
                    }
                }

                val micBuf = ByteArray(minBuf)
                val sysBuf = ByteArray(minBuf)
                val windowStream = ByteArrayOutputStream()
                val targetBytes = sampleRate * 2 * 3 // نافذة 3 ثوانٍ

                while (isRunning.get()) {
                    var micRead = 0
                    var sysRead = 0

                    if (micRecord != null) {
                        micRead = micRecord.read(micBuf, 0, micBuf.size)
                    }
                    if (sysRecord != null) {
                        sysRead = sysRecord.read(sysBuf, 0, sysBuf.size)
                    }

                    if (mode == "both" && micRead > 0 && sysRead > 0) {
                        val len = minOf(micRead, sysRead)
                        val mixed = ByteArray(len)
                        var i = 0
                        while (i + 1 < len) {
                            val s1 = ByteBuffer.wrap(micBuf, i, 2).order(ByteOrder.LITTLE_ENDIAN).short.toInt()
                            val s2 = ByteBuffer.wrap(sysBuf, i, 2).order(ByteOrder.LITTLE_ENDIAN).short.toInt()
                            val sum = ((s1 + s2) / 2).coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
                            ByteBuffer.wrap(mixed, i, 2).order(ByteOrder.LITTLE_ENDIAN).putShort(sum)
                            i += 2
                        }
                        windowStream.write(mixed, 0, len)
                    } else if (sysRead > 0) {
                        windowStream.write(sysBuf, 0, sysRead)
                    } else if (micRead > 0) {
                        windowStream.write(micBuf, 0, micRead)
                    } else {
                        Thread.sleep(50)
                    }

                    if (windowStream.size() >= targetBytes) {
                        val pcmBytes = windowStream.toByteArray()
                        windowStream.reset()
                        val b64 = Base64.encodeToString(pcmBytes, Base64.NO_WRAP)
                        sendEvent(
                            mapOf(
                                "type" to "audio_chunk",
                                "mimeType" to "audio/pcm;rate=16000",
                                "data" to b64
                            )
                        )
                    }
                }
            } catch (e: Exception) {
                sendEvent(mapOf("type" to "error", "message" to (e.message ?: "خطأ في تسجيل الصوت")))
            } finally {
                try {
                    micRecord?.stop()
                    micRecord?.release()
                } catch (_: Exception) {}
                try {
                    sysRecord?.stop()
                    sysRecord?.release()
                } catch (_: Exception) {}
            }
        }.apply { start() }
    }

    private fun stopCaptureInternal() {
        isRunning.set(false)
        try {
            captureThread?.join(500)
        } catch (_: Exception) {}
        captureThread = null
        try {
            mediaProjection?.stop()
        } catch (_: Exception) {}
        mediaProjection = null
    }

    private fun sendEvent(payload: Map<String, Any>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }

    override fun onDestroy() {
        stopCaptureInternal()
        super.onDestroy()
    }
}
