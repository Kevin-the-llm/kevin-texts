package io.github.kevin_the_llm.kevintexts

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.SurfaceTexture
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.Image
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import android.view.TextureView

/**
 * Shows the camera until it sees a QR code, then hands its text back
 * ([EXTRA_TEXT]). Pictures are read on the phone and never kept or sent.
 */
class ScanActivity : Activity() {
    private lateinit var preview: TextureView
    private lateinit var cameraHandler: Handler
    private val cameraThread = HandlerThread("scan")
    private var camera: CameraDevice? = null
    private var frames: ImageReader? = null
    @Volatile private var finished = false
    private var askedForCamera = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        preview = TextureView(this)
        setContentView(preview)
        cameraThread.start()
        cameraHandler = Handler(cameraThread.looper)
    }

    override fun onResume() {
        super.onResume()
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            openWhenPreviewIsReady()
        } else if (!askedForCamera) {
            askedForCamera = true
            requestPermissions(arrayOf(Manifest.permission.CAMERA), ASK_CAMERA)
        } else {
            // The person said no: back to the number, which they can read out.
            finish()
        }
    }

    override fun onPause() {
        closeCamera()
        super.onPause()
    }

    override fun onDestroy() {
        cameraThread.quitSafely()
        super.onDestroy()
    }

    private fun openWhenPreviewIsReady() {
        if (preview.isAvailable) {
            openCamera()
            return
        }
        preview.surfaceTextureListener = object : TextureView.SurfaceTextureListener {
            override fun onSurfaceTextureAvailable(surface: SurfaceTexture, width: Int, height: Int) {
                openCamera()
            }
            override fun onSurfaceTextureSizeChanged(surface: SurfaceTexture, width: Int, height: Int) {}
            override fun onSurfaceTextureDestroyed(surface: SurfaceTexture): Boolean = true
            override fun onSurfaceTextureUpdated(surface: SurfaceTexture) {}
        }
    }

    /** The camera on the back of the phone, or null if it has none. */
    private fun backCamera(manager: CameraManager): String? {
        for (id in manager.cameraIdList) {
            val facing = manager.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING)
            if (facing == CameraCharacteristics.LENS_FACING_BACK) return id
        }
        return null
    }

    private fun openCamera() {
        if (camera != null) return
        val manager = getSystemService(CameraManager::class.java)
        try {
            val id = backCamera(manager)
            if (id == null) {
                finish()
                return
            }
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    camera = device
                    startFrames(device)
                }
                override fun onDisconnected(device: CameraDevice) { device.close() }
                override fun onError(device: CameraDevice, error: Int) {
                    device.close()
                    finish()
                }
            }, cameraHandler)
        } catch (e: CameraAccessException) {
            Log.w(TAG, "the camera did not open")
            finish()
        } catch (e: SecurityException) {
            finish()
        }
    }

    /** Send the camera's pictures to the screen and to the QR reader. */
    private fun startFrames(device: CameraDevice) {
        val texture = preview.surfaceTexture ?: return
        texture.setDefaultBufferSize(FRAME_WIDTH, FRAME_HEIGHT)
        val screen = Surface(texture)
        val reader = ImageReader.newInstance(FRAME_WIDTH, FRAME_HEIGHT, ImageFormat.YUV_420_888, 2)
        reader.setOnImageAvailableListener({ source -> readNewestFrame(source) }, cameraHandler)
        frames = reader
        try {
            val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW)
            request.addTarget(screen)
            request.addTarget(reader.surface)
            request.set(
                CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
            // The newer call needs Android 9; this one works from Android 8.
            @Suppress("DEPRECATION")
            device.createCaptureSession(
                listOf(screen, reader.surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        try {
                            session.setRepeatingRequest(request.build(), null, cameraHandler)
                        } catch (e: CameraAccessException) {
                            finish()
                        } catch (e: IllegalStateException) {
                            // The camera closed while this was starting.
                        }
                    }
                    override fun onConfigureFailed(session: CameraCaptureSession) { finish() }
                },
                cameraHandler)
        } catch (e: CameraAccessException) {
            finish()
        } catch (e: IllegalStateException) {
            finish()
        }
    }

    private fun readNewestFrame(source: ImageReader) {
        val image = try { source.acquireLatestImage() } catch (e: IllegalStateException) { null }
        if (image == null) return
        val text = try { textIn(image) } finally { image.close() }
        if (text != null) done(text)
    }

    /** The QR code's text in one camera picture, or null. Only its grey part is looked at. */
    private fun textIn(image: Image): String? {
        val grey = image.planes[0]
        val rowLength = grey.rowStride
        val brightness = ByteArray(rowLength * image.height)
        val available = minOf(grey.buffer.remaining(), brightness.size)
        grey.buffer.get(brightness, 0, available)
        return SafetyCode.read(brightness, rowLength, image.width, image.height)
    }

    private fun done(text: String) {
        if (finished) return
        finished = true
        runOnUiThread {
            setResult(RESULT_OK, Intent().putExtra(EXTRA_TEXT, text))
            finish()
        }
    }

    private fun closeCamera() {
        camera?.close()
        camera = null
        frames?.close()
        frames = null
    }

    companion object {
        const val EXTRA_TEXT = "text"
        private const val TAG = "KevinTexts"
        private const val ASK_CAMERA = 1
        private const val FRAME_WIDTH = 1280
        private const val FRAME_HEIGHT = 720
    }
}
