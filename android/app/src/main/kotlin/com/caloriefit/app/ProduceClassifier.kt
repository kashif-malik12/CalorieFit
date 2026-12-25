package com.caloriefit.app

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileInputStream
import java.nio.FloatBuffer
import java.nio.channels.FileChannel

/** Single-photo inference, called on the serial background channel. */
internal class ProduceClassifier(private val context: Context) {
    private val env by lazy { OrtEnvironment.getEnvironment() }
    private val labels by lazy {
        context.assets.open("produce.txt").bufferedReader().use { it.readLines() }
    }
    private val extraLabels by lazy {
        try {
            context.assets.open("produce_extra.txt").bufferedReader().use {
                it.readLines().map { line -> line.trim() }.filter { line -> line.isNotEmpty() }
            }
        } catch (_: Exception) {
            emptyList()
        }
    }
    private val firstExtraIndex by lazy { labels.indexOfFirst { it == "-" } }
    private val foodExtraCount = 16 // Juice..Pasta in produce_extra.txt
    private val session = lazy {
        context.assets.openFd("produce.onnx").use { asset ->
            FileInputStream(asset.fileDescriptor).use { input ->
                val model = input.channel.map(FileChannel.MapMode.READ_ONLY, asset.startOffset, asset.length)
                OrtSession.SessionOptions().use { options ->
                    val threads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(2, 4)
                    options.setIntraOpNumThreads(threads)
                    env.createSession(model, options)
                }
            }
        }
    }

    @Synchronized fun close() {
        if (session.isInitialized()) session.value.close()
    }

    @Synchronized fun predict(path: String): List<String> {
        val inference = runInference(path) ?: return emptyList()
        val scores = inference.first
        val ranked = scores.indices.sortedByDescending { scores[it] }
        if (scores[ranked.first()] < 0.38f || labels[ranked.first()] == "-") return emptyList()
        return ranked.map { labels[it] }.filter { it != "-" }.take(4)
    }

    @Synchronized fun predictDetailed(path: String): Map<String, Any?> {
        val inference = runInference(path)
            ?: return mapOf(
                "topIsProduce" to false,
                "topScore" to 0.0,
                "choices" to emptyList<Map<String, Any>>(),
                "topExtraLabel" to null,
                "topExtraKind" to null,
                "embedding" to null,
            )
        val scores = inference.first
        val embedding = inference.second
        val ranked = scores.indices.sortedByDescending { scores[it] }
        val topIdx = ranked.first()
        val topScore = scores[topIdx].toDouble()
        val topIsProduce = topScore >= 0.38 && labels[topIdx] != "-"
        val choices = if (!topIsProduce) {
            emptyList()
        } else {
            ranked
                .filter { labels[it] != "-" }
                .take(5)
                .map { idx ->
                    mapOf(
                        "label" to labels[idx],
                        "score" to scores[idx].toDouble(),
                    )
                }
        }
        var topExtraLabel: String? = null
        var topExtraKind: String? = null
        if (!topIsProduce && topScore >= 0.35 && firstExtraIndex >= 0 && topIdx >= firstExtraIndex) {
            val extraOffset = topIdx - firstExtraIndex
            if (extraOffset in extraLabels.indices) {
                topExtraLabel = extraLabels[extraOffset]
                topExtraKind = if (extraOffset < foodExtraCount) "food" else "non_food"
            }
        }
        return mapOf(
            "topIsProduce" to topIsProduce,
            "topScore" to topScore,
            "choices" to choices,
            "topExtraLabel" to topExtraLabel,
            "topExtraKind" to topExtraKind,
            "embedding" to embedding,
        )
    }

    private fun isAllowedAppPath(file: File): Boolean {
        val path = file.path
        val roots = listOf(
            context.cacheDir.canonicalPath,
            context.filesDir.canonicalPath,
            File(context.applicationInfo.dataDir, "databases").canonicalPath,
        )
        return file.isFile && roots.any { root -> path.startsWith(root + File.separator) }
    }

    private fun runInference(path: String): Pair<FloatArray, DoubleArray?>? {
        val file = File(path).canonicalFile
        require(isAllowedAppPath(file))
        val data = preprocess(file)
        val model = session.value
        OnnxTensor.createTensor(env, FloatBuffer.wrap(data), longArrayOf(1, 3, 224, 224)).use { tensor ->
            model.run(mapOf("pixel_values" to tensor)).use { result ->
                val scores = (result[0].value as Array<*>)[0] as FloatArray
                require(scores.size == labels.size && scores.all { it.isFinite() })
                val embedding = if (result.size() > 1) {
                    val raw = (result[1].value as Array<*>)[0] as FloatArray
                    if (raw.size == 512 && raw.all { it.isFinite() }) {
                        DoubleArray(raw.size) { i -> raw[i].toDouble() }
                    } else null
                } else null
                return Pair(scores.copyOf(), embedding)
            }
        }
    }

    private fun preprocess(file: File): FloatArray {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        val edge = minOf(options.outWidth, options.outHeight)
        require(edge > 0)
        var sample = 1
        while (edge / (sample * 2) >= 448) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        val source = requireNotNull(BitmapFactory.decodeFile(file.path, options))
        val exif = ExifInterface(file)
        val size = minOf(source.width, source.height)
        val matrix = Matrix().apply {
            if (exif.isFlipped) postScale(-1f, 1f)
            postRotate(exif.rotationDegrees.toFloat())
            postScale(224f / size, 224f / size)
        }
        val bitmap = Bitmap.createBitmap(source, (source.width-size)/2, (source.height-size)/2,
            size, size, matrix, true)
        if (bitmap !== source) source.recycle()
        val area = 224 * 224
        val pixels = IntArray(area)
        bitmap.getPixels(pixels, 0, 224, 0, 0, 224, 224)
        bitmap.recycle()
        val data = FloatArray(3 * area)
        for (i in pixels.indices) {
            val rgb = pixels[i]
            data[i] = (((rgb shr 16) and 255) / 255f - .48145466f) / .26862954f
            data[i+area] = (((rgb shr 8) and 255) / 255f - .4578275f) / .26130258f
            data[i+2*area] = ((rgb and 255) / 255f - .40821073f) / .27577711f
        }
        return data
    }
}
