package com.archiveprocessor.capture

import android.os.Bundle
import android.os.Build
import android.content.Intent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.Surface
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.core.view.WindowCompat
import com.archiveprocessor.capture.capture.CaptureViewModel
import com.archiveprocessor.capture.net.DriveClient
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.OkHttpExecuting
import com.archiveprocessor.capture.ui.ArchiveCaptureTheme
import com.archiveprocessor.capture.ui.CaptureScreen
import com.archiveprocessor.capture.ui.ConnectScreen

class MainActivity : ComponentActivity() {
    private val capture: CaptureViewModel by viewModels()

    override fun onStart() {
        super.onStart()
        capture.setUsbForeground(true)
    }

    override fun onStop() {
        capture.setUsbForeground(false)
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        capture.usbAttachmentChanged()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // Draw edge-to-edge (transparent system bars) so the capture preview can reach under the status
        // bar. CaptureScreen handles its own insets (preview to the top, controls above the nav bar);
        // ConnectScreen is kept inside the safe area below so its title/QR don't slide under the bars.
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (BuildConfig.DEBUG && Build.HARDWARE == "ranchu") {
            intent.getIntExtra("scratchDrivePort", 0).takeIf { it in 1025..65535 }?.let { port ->
                val http = OkHttpExecuting()
                CaptureViewModel.driveClientForTest = DriveClient(
                    http = { method, url, headers, body ->
                        val prefix = "https://www.googleapis.com"
                        require(url.startsWith("$prefix/"))
                        http.execute(method, "http://10.0.2.2:$port" + url.removePrefix(prefix), headers, body)
                    },
                    token = { "scratch-drive" }
                )
                capture.connectCloud(MacEndpoint("", 0, "CHA234", "Scratch Mac", "cloud")) {}
            }
        }
        setContent {
            val dark = isSystemInDarkTheme()
            ArchiveCaptureTheme(darkTheme = dark) {
                val vm = capture
                // Derive from the observable endpoint so disconnect()/re-pair are reflected — a
                // one-way remembered flag would diverge from the source of truth.
                val onCaptureScreen = vm.endpoint != null

                // System-bar icon contrast: the capture screen is ALWAYS black (its preview reaches under
                // the status bar), so it needs light icons in either mode; the connect/pairing flow sits on
                // the themed surface, so its icons follow the theme (dark icons on the light surface, light
                // on the dark). Centralized here so it can never fight a per-screen override.
                LaunchedEffect(onCaptureScreen, dark) {
                    WindowCompat.getInsetsController(window, window.decorView)
                        .isAppearanceLightStatusBars = !dark && !onCaptureScreen
                }

                Surface(modifier = Modifier.fillMaxSize()) {
                    if (onCaptureScreen) CaptureScreen(vm)
                    else Box(Modifier.safeDrawingPadding()) { ConnectScreen(vm) { } }
                }
            }
        }
    }
}
