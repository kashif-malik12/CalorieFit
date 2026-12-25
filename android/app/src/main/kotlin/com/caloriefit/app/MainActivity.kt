package com.caloriefit.app

import android.app.ActivityManager
import android.net.Uri
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val produce by lazy { ProduceClassifier(applicationContext) }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        produce.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "com.caloriefit.app/produce",
            io.flutter.plugin.common.StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                when (call.method) {
                    "predict" -> {
                        try {
                            result.success(produce.predict(requireNotNull(path)))
                        } catch (_: Exception) {
                            result.error("produce_failed", "Unable to classify this photo.", null)
                        }
                    }
                    "predictDetailed" -> {
                        try {
                            result.success(produce.predictDetailed(requireNotNull(path)))
                        } catch (_: Exception) {
                            result.error("produce_failed", "Unable to classify this photo.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.caloriefit.app/barcode")
            .setMethodCallHandler { call, result ->
                if (call.method == "readPhoto") {
                    readBarcodePhoto(call.argument<String>("path"), result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.caloriefit.app/ocr")
            .setMethodCallHandler { call, result ->
                if (call.method == "readText") {
                    readNutritionLabelText(call.argument<String>("path"), result)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.caloriefit.app/privacy")
            .setMethodCallHandler { call, result ->
                if (call.method != "clearLocalData") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val manager = getSystemService(ActivityManager::class.java)
                if (manager?.clearApplicationUserData() != true) {
                    result.error("clear_failed", "Android could not clear app data.", null)
                } else {
                    result.success(null)
                }
            }
    }

    private fun resolveAllowedImage(path: String?): InputImage? {
        val photo = path?.let { File(it).canonicalFile } ?: return null
        val roots = listOf(
            cacheDir.canonicalPath,
            filesDir.canonicalPath,
            File(applicationInfo.dataDir, "databases").canonicalPath,
        )
        if (!photo.isFile || roots.none { root -> photo.path.startsWith(root + File.separator) }) {
            return null
        }
        return InputImage.fromFilePath(this, Uri.fromFile(photo))
    }

    private fun readBarcodePhoto(path: String?, result: MethodChannel.Result) {
        val image = try {
            resolveAllowedImage(path) ?: run {
                result.error("invalid_photo", "The camera photo is unavailable.", null)
                return
            }
        } catch (_: Exception) {
            result.error("invalid_photo", "The camera photo could not be opened.", null)
            return
        }
        val options = BarcodeScannerOptions.Builder().setBarcodeFormats(
            Barcode.FORMAT_EAN_13,
            Barcode.FORMAT_EAN_8,
            Barcode.FORMAT_UPC_A,
            Barcode.FORMAT_UPC_E,
            Barcode.FORMAT_ITF,
        ).build()
        val scanner = BarcodeScanning.getClient(options)
        scanner.process(image)
            .addOnSuccessListener { codes ->
                val unique = codes.mapNotNull { it.rawValue }.distinct()
                result.success(unique.singleOrNull())
            }
            .addOnFailureListener {
                result.error("scan_failed", "Barcode detection could not complete.", null)
            }
            .addOnCompleteListener { scanner.close() }
    }

    private fun readNutritionLabelText(path: String?, result: MethodChannel.Result) {
        val image = try {
            resolveAllowedImage(path) ?: run {
                result.error("invalid_photo", "The camera photo is unavailable.", null)
                return
            }
        } catch (_: Exception) {
            result.error("invalid_photo", "The camera photo could not be opened.", null)
            return
        }
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer.process(image)
            .addOnSuccessListener { visionText ->
                result.success(visionText.text)
            }
            .addOnFailureListener {
                result.error("ocr_failed", "Text recognition could not complete.", null)
            }
            .addOnCompleteListener { recognizer.close() }
    }
}
