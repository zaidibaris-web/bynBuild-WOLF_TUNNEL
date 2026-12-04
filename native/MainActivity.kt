package com.vpn.mytunnel

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayInputStream
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private val backend by lazy { GoBackend(applicationContext) }
    private val tunnel = object : Tunnel {
        override fun getName(): String = "mytunnel"
        override fun onStateChange(newState: Tunnel.State) {}
    }
    private var pendingConfig: String? = null
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mytunnel/vpn")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val cfg = call.arguments as? String
                        if (cfg == null) {
                            result.error("ERR", "إعداد غير صالح", null)
                        } else {
                            val intent = VpnService.prepare(this)
                            if (intent != null) {
                                pendingConfig = cfg
                                pendingResult = result
                                startActivityForResult(intent, 100)
                            } else {
                                up(cfg, result)
                            }
                        }
                    }
                    "disconnect" -> thread {
                        try {
                            backend.setState(tunnel, Tunnel.State.DOWN, null)
                            runOnUiThread { result.success(true) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("ERR", e.message ?: "فشل الفصل", null) }
                        }
                    }
                    "status" -> result.success(isUp())
                    "stats" -> {
                        val upNow = isUp()
                        var rx = 0L
                        var tx = 0L
                        if (upNow) {
                            try {
                                val s = backend.getStatistics(tunnel)
                                rx = s.totalRx()
                                tx = s.totalTx()
                            } catch (e: Exception) {
                            }
                        }
                        result.success(mapOf("up" to upNow, "rx" to rx, "tx" to tx))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun isUp(): Boolean = try {
        backend.getState(tunnel) == Tunnel.State.UP
    } catch (e: Exception) {
        false
    }

    private fun up(cfg: String, result: MethodChannel.Result) {
        thread {
            try {
                val config = Config.parse(ByteArrayInputStream(cfg.toByteArray()))
                backend.setState(tunnel, Tunnel.State.UP, config)
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("ERR", "فشل الاتصال: " + (e.message ?: ""), null) }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == 100) {
            val r = pendingResult
            val c = pendingConfig
            pendingResult = null
            pendingConfig = null
            if (r != null && c != null) {
                if (resultCode == Activity.RESULT_OK) up(c, r)
                else r.error("ERR", "تم رفض إذن VPN", null)
            }
        } else {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }
}
